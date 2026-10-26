defmodule AgenticAssistantPlatformVe.Chat.DurableTurnTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.{Chat, Tenants}
  alias AgenticAssistantPlatformVe.Chat.{Session, Turn, TurnLifecycle}

  defmodule FailingSender do
    def send(_, _, _, _), do: raise("synthetic-notification-unavailable")
    def finalize(_), do: :ok
  end

  setup do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})
    %{scope: scope, origin: origin, session: session}
  end

  test "conversation capability is issued once and only its digest is stored", ctx do
    assert {:ok, %{session: session, capability: capability}} =
             Chat.create_conversation(ctx.scope, ctx.origin)

    assert capability =~ ~r/\Acvc_[A-Za-z0-9_-]{43}\z/
    stored = Repo.get!(Session, session.id)
    assert Map.fetch!(stored, :capability_digest) == :crypto.hash(:sha256, capability)
    refute inspect(stored) =~ capability
    refute inspect(stored.metadata) =~ capability

    assert {:ok, %{id: id}} =
             Chat.authorize_conversation(ctx.scope, session.public_id, ctx.origin, capability)

    assert id == session.id

    assert {:error, :invalid_session} =
             Chat.authorize_conversation(ctx.scope, session.public_id, ctx.origin, "invalid")

    assert {:error, :invalid_session} =
             Chat.authorize_conversation(
               scope_fixture(),
               session.public_id,
               ctx.origin,
               capability
             )

    assert {:error, :origin_not_allowed} =
             Chat.authorize_conversation(
               ctx.scope,
               session.public_id,
               "https://denied.example",
               capability
             )
  end

  test "expired storage cannot be read through a stale session struct", ctx do
    assert {:ok, _} = Chat.append_user_message(ctx.scope, ctx.session, "Detalle sintético")

    Repo.update_all(from(s in Session, where: s.id == ^ctx.session.id),
      set: [expires_at: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    assert Chat.get_session_by_public_id(ctx.scope, ctx.session.public_id) == nil
    assert {:error, :session_expired} = Chat.list_recent_messages(ctx.scope, ctx.session)
  end

  test "started, redacted text and one terminal are durable and cursor replay does no work",
       ctx do
    {:ok, turn, :created} = submit(ctx, "durable_events_first")
    {:ok, running, _snapshot} = TurnLifecycle.claim(ctx.scope, turn.id)

    assert :ok = Chat.append_event(ctx.scope, running, %{type: :delta, text: "Hola"})
    assert {:ok, done} = TurnLifecycle.complete(ctx.scope, running, %{text: "Hola", summary: nil})
    assert done.status == "completed"

    assert {:ok, page} = Chat.events_after(ctx.scope, ctx.session.public_id, turn.public_id, 0)
    assert Enum.map(page.events, & &1.type) == ["turn.started", "text.delta", "turn.completed"]
    assert Enum.map(page.events, & &1.id) == Enum.sort(Enum.map(page.events, & &1.id))
    assert Enum.all?(page.events, &(&1.attempt == 1 and &1.generation == 1))
    assert Enum.at(page.events, 1).payload == %{"text" => "Hola"}

    assert {:error, :stale_attempt} =
             Chat.append_event(ctx.scope, running, %{type: :delta, text: "late"})

    assert {:error, :stale_attempt} =
             TurnLifecycle.complete(ctx.scope, running, %{text: "late", summary: nil})

    assert {:ok, %{events: []}} =
             Chat.events_after(ctx.scope, ctx.session.public_id, turn.public_id, page.cursor)

    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
  end

  test "queued cancellation has its own attempt even before a claim; retry cannot accept old output",
       ctx do
    {:ok, turn, :created} = submit(ctx, "durable_queued_cancel")

    assert {:ok, _} =
             Chat.cancel_turn(ctx.scope, ctx.session.public_id, ctx.origin, turn.public_id)

    assert {:ok, old} = Chat.events_after(ctx.scope, ctx.session.public_id, turn.public_id, 0)
    assert [%{type: "turn.cancelled", attempt: 1, generation: 0}] = old.events

    assert {:ok, retried, :retried} =
             Chat.retry_turn(
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               turn.public_id,
               "durable_retry_once"
             )

    assert {:ok, running, _} = TurnLifecycle.claim(ctx.scope, retried.id)
    assert {:ok, page} = Chat.events_after(ctx.scope, ctx.session.public_id, turn.public_id, 0)
    assert [%{type: "turn.started", attempt: 2, generation: 1}] = page.events

    assert {:error, :attempt_changed} =
             Chat.events_after(ctx.scope, ctx.session.public_id, turn.public_id, old.cursor)

    assert {:ok, _} = TurnLifecycle.fail(ctx.scope, running, :provider_unavailable)
  end

  test "suspension denies public reads but still permits one fenced failure settlement", ctx do
    {:ok, turn, :created} = submit(ctx, "durable_suspend_settle")
    {:ok, running, _} = TurnLifecycle.claim(ctx.scope, turn.id)

    {:ok, _} =
      Tenants.update_tenant(Tenants.get_tenant!(ctx.scope.tenant_id), %{status: "suspended"})

    assert {:ok, %{status: "failed"}} = TurnLifecycle.fail(ctx.scope, running, :tenant_inactive)
    assert {:error, :stale_attempt} = TurnLifecycle.fail(ctx.scope, running, :tenant_inactive)

    assert {:error, :tenant_inactive} =
             Chat.events_after(ctx.scope, ctx.session.public_id, turn.public_id, 0)

    assert Repo.get!(Turn, turn.id).status == "failed"

    assert Repo.aggregate(
             from(e in "chat_turn_events", where: e.chat_turn_id == ^turn.id and e.terminal),
             :count
           ) == 1
  end

  test "a notification failure cannot turn durable cancellation into a caller failure", ctx do
    {:ok, turn, :created} = submit(ctx, "durable_notify_failure")
    topic = AgenticAssistantPlatformVe.Chat.EventStore.topic(turn)

    :ok =
      Phoenix.PubSub.subscribe(AgenticAssistantPlatformVe.PubSub, topic,
        sender: {FailingSender, nil}
      )

    try do
      assert {:ok, %{status: "cancelled"}} =
               Chat.cancel_turn(ctx.scope, ctx.session.public_id, ctx.origin, turn.public_id)

      assert Repo.get!(Turn, turn.id).status == "cancelled"
    after
      Phoenix.PubSub.unsubscribe(AgenticAssistantPlatformVe.PubSub, topic)
    end
  end

  test "a real job insertion constraint failure rolls back message, sequence, turn and usage",
       ctx do
    before = Repo.get!(Session, ctx.session.id).next_turn_sequence
    usage = Repo.aggregate(AgenticAssistantPlatformVe.Usage.Event, :count)

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE oban_jobs DROP CONSTRAINT positive_max_attempts",
      [],
      log: false
    )

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE oban_jobs ADD CONSTRAINT positive_max_attempts CHECK(max_attempts > 0 AND queue <> 'chat') NOT VALID",
      [],
      log: false
    )

    assert {:error, :enqueue_failed} = submit(ctx, "durable_enqueue_fault")
    assert Repo.get!(Session, ctx.session.id).next_turn_sequence == before
    assert Repo.aggregate(Turn, :count) == 0
    assert Repo.aggregate(AgenticAssistantPlatformVe.Chat.Message, :count) == 0
    assert Repo.aggregate(AgenticAssistantPlatformVe.Usage.Event, :count) == usage
    assert Repo.aggregate(Oban.Job, :count) == 0

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE oban_jobs DROP CONSTRAINT positive_max_attempts",
      [],
      log: false
    )

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE oban_jobs ADD CONSTRAINT positive_max_attempts CHECK(max_attempts > 0)",
      [],
      log: false
    )
  end

  test "terminal persistence failure cannot accept a reply, summary or version", ctx do
    {:ok, turn, :created} = submit(ctx, "durable_terminal_fault")
    {:ok, running, snapshot} = TurnLifecycle.claim(ctx.scope, turn.id)

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE chat_turn_events DROP CONSTRAINT chat_turn_events_type",
      [],
      log: false
    )

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE chat_turn_events ADD CONSTRAINT chat_turn_events_type CHECK(type <> 'turn.completed') NOT VALID",
      [],
      log: false
    )

    result = %{
      text: "Hola",
      summary: %{text: "Síntesis", covered_sequence: 1, expected_version: snapshot.version}
    }

    assert {:error, :event_unavailable} = TurnLifecycle.complete(ctx.scope, running, result)
    assert Repo.get!(Turn, turn.id).status == "running"
    assert Repo.get!(Session, ctx.session.id).conversation_version == snapshot.version
    assert Repo.get!(Session, ctx.session.id).summary_redacted == nil

    assert Repo.aggregate(
             from(m in AgenticAssistantPlatformVe.Chat.Message, where: m.role == "assistant"),
             :count
           ) == 0

    assert Repo.aggregate(from(e in "chat_turn_events", where: e.terminal), :count) == 0
    # This sandbox transaction owns the temporary test constraint and rolls it back.
  end

  defp submit(ctx, key),
    do: Chat.submit_turn(ctx.scope, ctx.session.public_id, ctx.origin, key, "Hola")
end
