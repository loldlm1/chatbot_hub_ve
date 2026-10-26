defmodule AgenticAssistantPlatformVe.Chat.RetentionV2Test do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Chat, Repo}
  alias AgenticAssistantPlatformVe.Assistant.{Audit, Run, RunRequest}
  alias AgenticAssistantPlatformVe.Chat.{Retention, Session, TurnEvent, TurnLifecycle}
  alias AgenticAssistantPlatformVe.Providers.Model

  test "bounded pruning schedules scoped continuation to drain deferred dependent events" do
    {scope, session, _, _} = conversation()
    {other, _, _, _} = conversation()
    expired = DateTime.add(DateTime.utc_now(:second), -1)

    Repo.update_all(from(s in Session, where: s.id == ^session.id),
      set: [expires_at: expired, summary_expires_at: expired]
    )

    assert :ok =
             Chat.Workers.RetentionWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id, "limit" => 1}
             })

    worker = "AgenticAssistantPlatformVe.Chat.Workers.RetentionWorker"

    jobs =
      Repo.all(
        from(j in Oban.Job, where: j.worker == ^worker and j.state in ["available", "scheduled"])
      )

    assert [job] = jobs
    assert job.args == %{"tenant_id" => scope.tenant_id, "limit" => 1, "dry_run" => false}

    assert Repo.aggregate(from(e in TurnEvent, where: e.tenant_id == ^scope.tenant_id), :count) ==
             1

    assert Repo.aggregate(from(e in TurnEvent, where: e.tenant_id == ^other.tenant_id), :count) ==
             2

    assert :ok =
             Chat.Workers.RetentionWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id, "limit" => 1, "dry_run" => true}
             })

    assert Repo.aggregate(from(j in Oban.Job, where: j.worker == ^worker), :count) == 1
  end

  for pending <- [true, false] do
    @pending pending
    test "bounded pruning drains events before cascading #{(@pending && "running") || "terminal"} turn detail" do
      {scope, session, run, request} = conversation(settle: false)
      turn = Repo.one!(from(t in Chat.Turn, where: t.chat_session_id == ^session.id))

      for _ <- 1..2,
          do: assert(:ok = Chat.EventStore.append(scope, turn, %{type: :delta, text: "Dato"}))

      unless @pending do
        {:ok, _} = Audit.finish_request(scope, request.id, :completed)
        {:ok, _} = Audit.finish_run(scope, run.id, :completed, %{})
        {:ok, _} = TurnLifecycle.complete(scope, turn, %{text: "Dato"})
      end

      before = Repo.aggregate(from(e in TurnEvent, where: e.chat_turn_id == ^turn.id), :count)
      future = DateTime.add(DateTime.utc_now(:second), 8, :day)
      assert {:ok, stats} = Retention.run(now: future, tenant_id: scope.tenant_id, limit: 1)

      after_count =
        Repo.aggregate(from(e in TurnEvent, where: e.chat_turn_id == ^turn.id), :count)

      added_terminal = if @pending, do: 1, else: 0
      assert before + added_terminal - after_count == stats.expired_events
      assert stats.expired_events == 1
      assert Repo.get(Chat.Message, turn.user_message_id)

      for _ <- 1..8 do
        assert {:ok, next} = Retention.run(now: future, tenant_id: scope.tenant_id, limit: 1)
        assert next.expired_events <= 1
      end

      refute Repo.get(Chat.Turn, turn.id)
      assert Repo.get!(Run, run.id)
      assert Repo.get!(RunRequest, request.id)
    end
  end

  test "expired cancelled turns settle pending accounting before their detail cascades" do
    {scope, session, run, request} = conversation(settle: false)
    turn = Repo.one!(from(t in Chat.Turn, where: t.chat_session_id == ^session.id))
    {:ok, _} = TurnLifecycle.cancel(scope, session.public_id, session.origin, turn.public_id)

    assert {:ok, _} =
             Retention.run(
               now: DateTime.add(DateTime.utc_now(:second), 8, :day),
               tenant_id: scope.tenant_id
             )

    refute Repo.get(Chat.Turn, turn.id)
    assert Repo.get!(Run, run.id).status == "ambiguous"
    assert Repo.get!(RunRequest, request.id).status == "ambiguous"
  end

  for invalid <- [nil, "invalid", 0, -1] do
    @invalid invalid
    test "pruning job rejects explicit invalid tenant #{inspect(@invalid)} before any deletion" do
      {scope, session, run, _} = conversation()

      Repo.update_all(from(m in Chat.Message, where: m.chat_session_id == ^session.id),
        set: [retention_until: DateTime.add(DateTime.utc_now(:second), -1)]
      )

      {:ok, event} =
        AgenticAssistantPlatformVe.Usage.record_event(scope, %{
          event_type: "chat.message",
          source: "chat",
          occurred_at: DateTime.add(DateTime.utc_now(:second), -100, :day)
        })

      before = Repo.aggregate(Chat.Message, :count)

      assert {:cancel, "invalid_scope"} =
               AgenticAssistantPlatformVe.Usage.Workers.PruneWorker.perform(%Oban.Job{
                 args: %{
                   "tenant_id" => @invalid,
                   "cutoff" => DateTime.to_iso8601(DateTime.add(DateTime.utc_now(), 1, :day))
                 }
               })

      assert Repo.get!(AgenticAssistantPlatformVe.Usage.Event, event.id)
      assert Repo.get!(Run, run.id)

      assert {:error, :invalid_scope} =
               AgenticAssistantPlatformVe.Usage.prune_events_before(DateTime.utc_now(),
                 tenant_id: @invalid
               )

      assert {:cancel, "invalid_scope"} =
               Chat.Workers.RetentionWorker.perform(%Oban.Job{args: %{"tenant_id" => @invalid}})

      assert Repo.aggregate(Chat.Message, :count) == before
    end
  end

  test "seven-day messages, summaries and events expire without cascading into safe accounting" do
    {scope, session, run, request} = conversation()
    {other, other_session, other_run, _} = conversation()
    future = DateTime.add(DateTime.utc_now(:second), 8, :day)

    assert {:ok, %{expired_events: count}} =
             Retention.run(now: future, tenant_id: scope.tenant_id)

    assert count > 0
    assert Repo.get!(Session, session.id).summary_redacted == nil
    assert Repo.get!(Session, session.id).summary_expires_at == nil

    assert Repo.aggregate(from(e in TurnEvent, where: e.tenant_id == ^scope.tenant_id), :count) ==
             0

    assert Repo.get!(Run, run.id)
    assert Repo.get!(RunRequest, request.id)
    assert Repo.get!(Session, other_session.id).summary_redacted != nil
    assert Repo.get!(Run, other_run.id).tenant_id == other.tenant_id
  end

  test "safe run/request retention is bounded to 90 days and remains tenant-scoped" do
    {scope, _, run, request} = conversation()
    {_, _, other_run, other_request} = conversation()
    cutoff = DateTime.add(DateTime.utc_now(), 91, :day)
    assert {:ok, 1} = Audit.prune(cutoff, tenant_id: scope.tenant_id)
    assert Repo.get(Run, run.id) == nil
    assert Repo.get(RunRequest, request.id) == nil
    assert Repo.get!(Run, other_run.id)
    assert Repo.get!(RunRequest, other_request.id)
  end

  for dispatched <- [false, true] do
    @dispatched dispatched
    test "expiry settles #{(@dispatched && "dispatched") || "reserved"} accounting before deleting its turn" do
      {scope, session, run, request} = conversation(settle: false, dispatched: @dispatched)

      assert {:ok, _} =
               Retention.run(
                 now: DateTime.add(DateTime.utc_now(:second), 8, :day),
                 tenant_id: scope.tenant_id
               )

      assert Repo.get!(Session, session.id).status == "expired"
      assert Repo.get!(Run, run.id).status == if(@dispatched, do: "ambiguous", else: "failed")

      assert Repo.get!(RunRequest, request.id).status ==
               if(@dispatched, do: "ambiguous", else: "failed")

      assert Repo.get!(RunRequest, request.id).provider_cost == nil
    end
  end

  test "closed summaries expire and malformed explicit tenant scope cannot broaden pruning" do
    {scope, session, _, _} = conversation()
    {:ok, _} = Chat.close_session(scope, session.public_id)
    future = DateTime.add(DateTime.utc_now(:second), 8, :day)
    assert {:error, :invalid_scope} = Retention.run(now: future, tenant_id: "invalid")
    assert Repo.get!(Session, session.id).summary_redacted != nil
    assert {:ok, _} = Retention.run(now: future, tenant_id: scope.tenant_id)
    current = Repo.get!(Session, session.id)
    assert current.summary_redacted == nil
    assert current.summary_covered_sequence == nil
    assert current.summary_version == nil
    assert current.summary_expires_at == nil
  end

  defp conversation(opts \\ []) do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})

    {:ok, turn, :created} =
      Chat.submit_turn(scope, session.public_id, origin, "retention_v2_initial", "Prefiero azul")

    {:ok, running, snapshot} = TurnLifecycle.claim(scope, turn.id)
    {:ok, run} = Audit.start(scope, Map.put(snapshot, :config_hash, String.duplicate("a", 64)))

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "synthetic-fixture"
    }

    {:ok, request} = Audit.reserve_request(scope, run.id, model, :answer)
    if Keyword.get(opts, :dispatched, true), do: Audit.mark_dispatched(scope, request.id)

    if Keyword.get(opts, :settle, true) do
      {:ok, _} = Audit.finish_request(scope, request.id, :completed)
      {:ok, _} = Audit.finish_run(scope, run.id, :completed, %{})

      {:ok, _} =
        TurnLifecycle.complete(scope, running, %{
          text: "Azul",
          summary: %{
            text: "Prefiere azul",
            covered_sequence: 1,
            expected_version: snapshot.version
          }
        })
    end

    {scope, session, run, request}
  end
end
