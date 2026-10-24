defmodule AgenticAssistantPlatformVe.AgentRuntime.TurnExecutionTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{AgentRuntime, Chat}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run, TurnExecution}
  alias AgenticAssistantPlatformVe.Chat.{Turn, Message}

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "Hola",
        client_turn_id: "native-binding-123",
        enqueue?: false
      )

    %{scope: scope, session: session, turn: turn}
  end

  test "binding derives current session, owner and retry generation; foreign callers fail", f do
    assert {:error, :not_found} = TurnExecution.enqueue(scope_fixture(), f.turn)
    assert {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    assert run.chat_turn_id == f.turn.id
    assert run.turn_generation == 0
    assert {:ok, same} = TurnExecution.enqueue(f.scope, f.turn)
    assert same.id == run.id
    assert Repo.aggregate(Run, :count) == 1
  end

  test "completion inserts transcript and terminal state in one fenced transaction", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    assert {:ok, %{status: "running"}} = TurnExecution.start(lease)
    assert {:ok, turn} = TurnExecution.complete(lease, answer())
    assert turn.status == "completed"
    assert turn.assistant_message.content_redacted == "Hola, puedo ayudarte."
    assert Repo.get!(Run, run.id).status == "completed"
    assert Repo.aggregate(Message, :count) == 2
    assert {:error, :stale_execution} = TurnExecution.complete(lease, answer())
    assert Repo.aggregate(Message, :count) == 2
  end

  test "tenant turn authority retains the active assistant binding", f do
    {:ok, assistant} =
      AgenticAssistantPlatformVe.Assistants.ensure_default_tenant_assistant(f.scope)

    f.session |> Ecto.Changeset.change(assistant_id: assistant.id) |> Repo.update!()
    f.turn |> Ecto.Changeset.change(assistant_id: assistant.id) |> Repo.update!()
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    assert {:ok, _} = AgentRuntime.emit(lease, "status", %{"status" => "running"})
    {:ok, _} = AgenticAssistantPlatformVe.Assistants.disable_assistant(assistant)

    assert {:error, :scope_unavailable} =
             AgentRuntime.emit(lease, "status", %{"status" => "late"})
  end

  test "tenant turn authority rejects saved foreign knowledge before checkpoint access", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    other = scope_fixture()

    Repo.insert!(%AgentRuntime.CatalogEvidence.Row{
      reference: Ecto.UUID.generate(),
      run_id: run.id,
      source_tenant_id: other.tenant_id,
      product_id: 1,
      citation: %{},
      expires_at: DateTime.add(DateTime.utc_now(), 60, :second)
    })

    saver = AgentRuntime.CheckpointStore.new(lease)

    assert {:error, :knowledge_scope_changed} =
             AgentRuntime.CheckpointStore.fetch_tuple(saver, %{
               "configurable" => %{"thread_id" => run.id}
             })

    assert {:error, :knowledge_scope_changed} =
             AgentRuntime.emit(lease, "status", %{"status" => "late"})
  end

  test "invalid final output leaves no orphan assistant message or completed turn", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, _} = TurnExecution.start(lease)
    assert {:error, :invalid_answer} = TurnExecution.complete(lease, "private malformed response")
    assert Repo.get!(Turn, f.turn.id).status == "running"
    assert Repo.get!(Run, run.id).status == "running"
    assert Repo.aggregate(Message, :count) == 1
  end

  test "a lost worker cannot publish after a new retry generation is running", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, old} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, _} = TurnExecution.start(old)
    {:ok, _} = AgentRuntime.cancel({:tenant, f.scope.tenant_id}, run.id)

    {:ok, _} =
      AgenticAssistantPlatformVe.Chat.TurnLifecycle.requeue_failed(
        f.scope,
        Repo.get!(Turn, f.turn.id)
      )

    {:ok, next_run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, next} = Admission.claim({:tenant, f.scope.tenant_id}, next_run.id)
    {:ok, _} = TurnExecution.start(next)
    assert {:error, :stale_execution} = TurnExecution.complete(old, answer())
    assert Repo.aggregate(Message, :count) == 1
    assert Repo.get!(Turn, f.turn.id).status == "running"
    assert {:ok, completed} = TurnExecution.complete(next, answer())
    assert completed.retry_count == 1
    assert Repo.aggregate(Message, :count) == 2
  end

  test "turn cancellation and changed generation revoke every fresh lease check", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, _} = TurnExecution.start(lease)
    turn = Repo.get!(Turn, f.turn.id)

    {:ok, _, :requested} =
      AgenticAssistantPlatformVe.Chat.TurnLifecycle.request_cancellation(f.scope, turn)

    assert {:error, :turn_cancelled} = Admission.with_lease(lease, fn _, _ -> :ok end)
    assert {:error, :turn_cancelled} = TurnExecution.complete(lease, answer())
    assert Repo.aggregate(Message, :count) == 1
  end

  test "terminal runtime failure atomically settles only the bound current turn", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, _} = TurnExecution.start(lease)
    {:ok, _} = AgentRuntime.finish(lease, "unavailable")
    assert Repo.get!(Turn, f.turn.id).status == "failed"
    assert Repo.get!(Turn, f.turn.id).error_type == "provider_unavailable"
    assert Repo.aggregate(Message, :count) == 1
  end

  test "public turn stream releases its subscription on consumer halt", f do
    stream =
      AgenticAssistantPlatformVe.Chat.TurnEvents.stream(f.turn, fn _ ->
        [AgenticAssistantPlatformVe.Chat.StreamEvent.started()]
      end)

    assert [%{type: :started}] = Enum.take(stream, 1)

    AgenticAssistantPlatformVe.Chat.TurnEvents.broadcast(
      f.turn,
      AgenticAssistantPlatformVe.Chat.StreamEvent.delta("later")
    )

    refute_receive {:chat_turn_event, _, _, _}, 30
  end

  test "a turn stream ignores queued events for another turn", f do
    send(
      self(),
      {:chat_turn_event, "foreign-turn", 0,
       AgenticAssistantPlatformVe.Chat.StreamEvent.delta("foreign")}
    )

    send(
      self(),
      {:chat_turn_event, f.turn.public_id, f.turn.retry_count,
       AgenticAssistantPlatformVe.Chat.StreamEvent.delta("current")}
    )

    stream = AgenticAssistantPlatformVe.Chat.TurnEvents.stream(f.turn)
    assert [%{content: "current"}] = Enum.take(stream, 1)
  end

  test "widget enqueue and deduplication create one native root in the turn transaction", f do
    assert {:ok, %{turn: turn, created?: true}} =
             Chat.start_widget_turn(f.scope, f.session.public_id, "Segundo",
               client_turn_id: "native-atomic-enqueue-123"
             )

    assert %Run{turn_generation: 0, chat_turn_id: turn_id} =
             run = Repo.get_by(Run, chat_turn_id: turn.id)

    assert turn_id == turn.id

    assert {:ok, %{created?: false}} =
             Chat.start_widget_turn(f.scope, f.session.public_id, "Duplicado",
               client_turn_id: "native-atomic-enqueue-123"
             )

    assert Repo.aggregate(Run, :count) == 1

    assert Repo.aggregate(
             from(j in Oban.Job,
               where: j.worker == "AgenticAssistantPlatformVe.AgentRuntime.RunWorker"
             ),
             :count
           ) == 1

    assert run.chat_session_id == f.session.id
  end

  test "disabled runtime rolls back the complete new message and turn", f do
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: false)

    assert {:error, :runtime_disabled} =
             Chat.start_widget_turn(f.scope, f.session.public_id, "Segundo",
               client_turn_id: "native-enqueue-disabled-123"
             )

    assert Repo.aggregate(Turn, :count) == 1
    assert Repo.aggregate(Message, :count) == 1
    assert Repo.aggregate(Run, :count) == 0
  end

  test "widget cancellation promptly fences the root and emits cancelling before cancelled", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, _} = TurnExecution.start(lease)
    :ok = AgenticAssistantPlatformVe.Chat.TurnEvents.subscribe(f.turn)

    assert {:ok, cancelled} =
             Chat.cancel_widget_turn(f.scope, f.session.public_id, f.turn.public_id)

    assert cancelled.status == "cancelled"
    assert Repo.get!(Run, run.id).status == "cancelled"
    assert_received {:chat_turn_event, _, _, %{type: :cancelling}}
    assert_received {:chat_turn_event, _, _, %{type: :cancelled}}
    assert {:error, :stale_execution} = TurnExecution.complete(lease, answer())
    assert Repo.aggregate(Message, :count) == 1
  end

  test "database rejects a partially populated authoritative turn binding", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)

    assert_raise Ecto.ConstraintError, fn ->
      Repo.update!(Ecto.Changeset.change(run, turn_generation: nil), mode: :savepoint)
    end
  end

  test "organization turns enqueue against their own provider owner", _f do
    organization = organization_fixture()

    {:ok, assistant} =
      AgenticAssistantPlatformVe.Assistants.ensure_default_organization_assistant(organization)

    {:ok, scope} =
      AgenticAssistantPlatformVe.Assistants.RuntimeScope.from_organization_assistant(assistant)

    {:ok, session} = Chat.start_session(scope, origin: "https://mall.example.com")

    assert {:ok, %{turn: turn}} =
             Chat.start_runtime_turn(scope, session.public_id, "Hola mall",
               client_turn_id: "native-org-enqueue-123"
             )

    assert %Run{organization_id: id, tenant_id: nil} =
             run = Repo.get_by(Run, chat_turn_id: turn.id)

    assert id == organization.id
    assert {:ok, lease} = Admission.claim({:organization, id}, run.id)
    assert {:ok, %{status: "running"}} = TurnExecution.start(lease)
  end

  test "worker settles cancellation discovered before claim", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)

    {:ok, _, _} =
      AgenticAssistantPlatformVe.Chat.TurnLifecycle.request_cancellation(f.scope, f.turn)

    assert :ok =
             AgenticAssistantPlatformVe.AgentRuntime.RunWorker.perform(%Oban.Job{
               args: %{"run_id" => run.id}
             })

    assert Repo.get!(Run, run.id).status == "cancelled"
    assert Repo.get!(Turn, f.turn.id).status == "cancelled"
  end

  test "a delayed terminal broadcast from the cancelled generation cannot terminate its retry",
       f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, old_lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, _} = TurnExecution.start(old_lease)
    # Hold the old cancellation's notification after its transaction commits.
    {:ok, old, :requested} =
      AgenticAssistantPlatformVe.Chat.TurnStore.request_cancellation(
        f.scope,
        f.session.public_id,
        f.turn.public_id
      )

    {:ok, retried} = Chat.retry_widget_turn(f.scope, f.session.public_id, f.turn.public_id)
    next_run = Repo.get_by!(Run, chat_turn_id: f.turn.id, turn_generation: 1)
    {:ok, next} = Admission.claim({:tenant, f.scope.tenant_id}, next_run.id)
    {:ok, running} = TurnExecution.start(next)
    parent = self()

    consumer =
      Task.async(fn ->
        stream =
          AgenticAssistantPlatformVe.Chat.TurnEvents.stream(running, fn _ ->
            send(parent, :retry_subscribed)
            []
          end)

        Enum.to_list(stream)
      end)

    assert_receive :retry_subscribed

    AgenticAssistantPlatformVe.Chat.TurnEvents.broadcast(
      old,
      AgenticAssistantPlatformVe.Chat.TurnEvents.cancelling_event(old)
    )

    AgenticAssistantPlatformVe.Chat.TurnEvents.broadcast(
      old,
      AgenticAssistantPlatformVe.Chat.TurnEvents.cancelled_event(old)
    )

    {:ok, completed} = TurnExecution.complete(next, answer())
    AgenticAssistantPlatformVe.AgentRuntime.ChatEventAdapter.completed(completed)
    assert [%{type: :completed}] = Task.await(consumer, 1_000)
    assert completed.retry_count == retried.retry_count
  end

  test "a committed answer is recovered when its completion notification is lost", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, running} = TurnExecution.start(lease)
    parent = self()

    consumer =
      Task.async(fn ->
        AgenticAssistantPlatformVe.Chat.TurnEvents.stream(running, fn _ ->
          send(parent, :catchup_subscribed)
          []
        end)
        |> Enum.to_list()
      end)

    assert_receive :catchup_subscribed
    {:ok, completed} = TurnExecution.complete(lease, answer())
    # The process died here, before sending any PubSub terminal notification.
    assert [%{type: :completed, metadata: metadata}] = Task.await(consumer, 2_000)
    assert metadata["assistant_message"].id == completed.assistant_message.id
  end

  test "a stream created before retry cannot attach to a later generation", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, _} = AgentRuntime.cancel({:tenant, f.scope.tenant_id}, run.id)
    old_stream = AgenticAssistantPlatformVe.Chat.TurnEvents.stream(f.turn)
    {:ok, _} = Chat.retry_widget_turn(f.scope, f.session.public_id, f.turn.public_id)
    assert [%{type: :failed, error: %{type: :provider_unavailable}}] = Enum.to_list(old_stream)
  end

  test "synchronous compatibility waits for a root already owned by Oban", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, _} = TurnExecution.start(lease)
    caller = Task.async(fn -> Chat.run_widget_turn(f.scope, f.turn) end)
    refute Task.yield(caller, 100)
    {:ok, _} = TurnExecution.complete(lease, answer())
    assert {:ok, %{status: "completed"}} = Task.await(caller, 2_000)
  end

  test "synchronous compatibility preserves its return shape when capacity is busy", f do
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      store_roots: 0
    )

    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    caller = Task.async(fn -> Chat.run_widget_turn(f.scope, f.turn) end)
    refute Task.yield(caller, 100)
    assert Repo.get!(Run, run.id).status == "queued"
    {:ok, _} = AgentRuntime.cancel({:tenant, f.scope.tenant_id}, run.id)
    assert {:ok, %{status: "cancelled"}} = Task.await(caller, 2_000)
  end

  test "compatibility normalizes admission errors and preserves validation errors", f do
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: false)

    assert {:error, %{reason: %{type: :provider_unavailable}}} =
             Chat.respond_to_user_message_stream(f.scope, f.session, "Hola")

    assert {:error, :not_found} =
             Chat.respond_to_user_message_stream(scope_fixture(), f.session, "Hola")

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      queue_roots: 0
    )

    assert {:error, %{reason: %{type: :provider_unavailable}}} =
             Chat.respond_to_user_message_stream(f.scope, f.session, "Hola")

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    {:ok, _} = TurnExecution.enqueue(f.scope, f.turn)

    assert {:error, %{reason: %{type: :provider_unavailable}}} =
             Chat.respond_to_user_message_stream(f.scope, f.session, "Hola")
  end

  test "a queued completion notification cannot publish after session closure", f do
    {:ok, run} = TurnExecution.enqueue(f.scope, f.turn)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {:ok, running} = TurnExecution.start(lease)
    parent = self()

    consumer =
      Task.async(fn ->
        AgenticAssistantPlatformVe.Chat.TurnEvents.stream(running, fn _ ->
          send(parent, :closure_subscribed)
          []
        end)
        |> Enum.to_list()
      end)

    assert_receive :closure_subscribed
    {:ok, completed} = TurnExecution.complete(lease, answer())
    f.session |> Ecto.Changeset.change(status: "closed") |> Repo.update!()
    AgenticAssistantPlatformVe.AgentRuntime.ChatEventAdapter.completed(completed)
    assert [%{type: :failed, error: %{type: :provider_unavailable}}] = Task.await(consumer, 2_000)
  end

  defp answer,
    do:
      Jason.encode!(%{
        answer_text: "Hola, puedo ayudarte.",
        card_mode: "none",
        selected_citation_keys: []
      })
end
