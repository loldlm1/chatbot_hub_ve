defmodule AgenticAssistantPlatformVe.ChatTurnTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle
  alias AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.Chat.Workers.TurnWorker
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorker
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.Attempts

  setup :restore_runtime_adoption_config

  test "runtime turns can be persisted for organization assistants without tenant worker enqueue" do
    tenant = tenant_fixture()
    organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant)
    {:ok, runtime_scope} = RuntimeScope.from_organization_assistant(assistant)
    {:ok, session} = Chat.start_session(runtime_scope, origin: "https://mall.example.com")

    assert {:ok, %{turn: turn, created?: true}} =
             Chat.start_runtime_turn(runtime_scope, session.public_id, "Hola mall",
               client_turn_id: "org_runtime_turn_123"
             )

    assert turn.scope_type == "organization"
    assert turn.tenant_id == nil
    assert turn.organization_id == organization.id
    assert turn.assistant_id == assistant.id
    assert turn.user_message.scope_type == "organization"

    assert %Turn{id: turn_id} = Chat.get_turn(runtime_scope, turn.id)
    assert turn_id == turn.id
    assert Chat.get_turn_by_public_id(runtime_scope, session, turn.public_id).id == turn.id
    assert Enum.map(Chat.list_recent_turns(runtime_scope, session), & &1.id) == [turn.id]

    assert {:ok, %{turn: same_turn, created?: false}} =
             Chat.start_runtime_turn(runtime_scope, session.public_id, "Hola repetido",
               client_turn_id: "org_runtime_turn_123"
             )

    assert same_turn.id == turn.id
    assert Enum.map(Chat.list_recent_messages(runtime_scope, session), & &1.role) == ["user"]

    other_organization = organization_fixture()
    {:ok, other_assistant} = Assistants.ensure_default_organization_assistant(other_organization)
    {:ok, other_runtime_scope} = RuntimeScope.from_organization_assistant(other_assistant)

    assert Chat.get_turn(other_runtime_scope, turn.id) == nil
    assert {:error, :not_found} = Chat.list_recent_turns(other_runtime_scope, session)
  end

  test "widget turns dedupe repeated client ids and complete through one durable job" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: first_turn, created?: true}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_same_123"
             )

    assert {:ok, %{turn: second_turn, created?: false}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola otra vez",
               client_turn_id: "widget_turn_same_123"
             )

    assert first_turn.id == second_turn.id
    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]

    assert :ok =
             perform_job(TurnWorker, %{
               "tenant_id" => scope.tenant_id,
               "chat_turn_id" => first_turn.id
             })

    assert %Turn{status: "completed", public_status: "completed"} =
             Chat.get_turn(scope, first_turn.id)

    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == [
             "user",
             "assistant"
           ]
  end

  test "explicit retry requeues a failed turn without duplicating the user message" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_retry_123"
             )

    assert {:ok, _turn} =
             turn
             |> Turn.update_changeset(%{
               status: "failed",
               public_status: "failed",
               error_type: "timeout",
               error_message: "Provider timed out",
               metadata: %{
                 "locale" => "es",
                 "failure_category" => "provider_unavailable",
                 "provider_retry" => %{"cooldown_ms" => 1_000}
               }
             })
             |> Repo.update()

    assert {:ok, retried_turn} =
             Chat.retry_widget_turn(scope, session.public_id, turn.public_id)

    assert retried_turn.status == "queued"
    assert retried_turn.public_status == "searching"
    assert retried_turn.retry_count == 1
    assert retried_turn.metadata["locale"] == "es"
    refute Map.has_key?(retried_turn.metadata, "failure_category")
    refute Map.has_key?(retried_turn.metadata, "provider_retry")
    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]
  end

  test "widget turn reads and retry remain tenant scoped" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_tenant_123",
               enqueue?: false
             )

    assert Chat.get_turn(other_scope, turn.id) == nil
    assert Chat.get_turn_by_public_id(other_scope, session, turn.public_id) == nil
    assert {:error, :not_found} = Chat.list_recent_turns(other_scope, session)

    assert {:error, :not_found} =
             Chat.retry_widget_turn(other_scope, session.public_id, turn.public_id)
  end

  test "running turns are not executed a second time" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_running_123"
             )

    assert {:ok, running_turn} =
             turn
             |> Turn.update_changeset(%{status: "running", public_status: "thinking"})
             |> Repo.update()

    assert {:ok, skipped_turn} = Chat.run_widget_turn(scope, running_turn)
    assert skipped_turn.status == "running"
    assert skipped_turn.public_status == "thinking"
    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]
    assert Attempts.list_for_session(scope, session) == []
  end

  test "running turns receive a backend deadline" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_deadline_123",
               enqueue?: false
             )

    assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)
    assert running_turn.status == "running"
    assert %DateTime{} = running_turn.deadline_at
    assert DateTime.compare(running_turn.deadline_at, running_turn.started_at) == :gt
  end

  test "turn cancellation is requested, settled, retryable, and ignored by deadline worker" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Cancela esto",
               client_turn_id: "widget_turn_cancel_lifecycle_123",
               enqueue?: false
             )

    assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

    assert {:ok, cancelling_turn, :requested} =
             TurnLifecycle.request_cancellation(scope, running_turn, source: "widget")

    assert cancelling_turn.status == "running"
    assert cancelling_turn.public_status == "searching"
    assert cancelling_turn.metadata["cancellation_requested"] == true
    assert cancelling_turn.metadata["cancellation_source"] == "widget"
    refute inspect(cancelling_turn.metadata) =~ "aapv_wgt_"

    assert {:ok, cancelled_turn} =
             TurnLifecycle.mark_cancelled(scope, cancelling_turn,
               checkpoint: "after_planner",
               source: "widget"
             )

    assert cancelled_turn.status == "cancelled"
    assert cancelled_turn.public_status == "cancelled"
    assert cancelled_turn.metadata["cancellation_checkpoint"] == "after_planner"

    assert :ok =
             perform_job(TurnDeadlineWorker, %{
               "tenant_id" => scope.tenant_id,
               "chat_turn_id" => cancelled_turn.id
             })

    assert %Turn{status: "cancelled"} = Chat.get_turn(scope, cancelled_turn.id)

    assert {:ok, retried_turn} =
             Chat.retry_widget_turn(scope, session.public_id, cancelled_turn.public_id)

    assert retried_turn.status == "queued"
    assert retried_turn.public_status == "searching"
    assert retried_turn.retry_count == 1
    refute Map.has_key?(retried_turn.metadata, "cancellation_requested")
    refute Map.has_key?(retried_turn.metadata, "cancellation_checkpoint")
  end

  test "completed widget turns enqueue memory ingestion without running it inline" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_memory_ingest_123",
               enqueue?: false
             )

    assert {:ok, completed_turn} = Chat.run_widget_turn(scope, turn)

    assert completed_turn.status == "completed"

    assert_enqueued(
      worker: IngestTurnWorker,
      args: %{
        "tenant_id" => scope.tenant_id,
        "memory_chat_turn_id" => completed_turn.id,
        "job_kind" => "agent_memory_ingest_turn"
      }
    )

    assert AgentMemory.get_session_by_chat_session(scope, session) == nil
  end

  test "failed widget turns do not enqueue normal memory ingestion" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_memory_failed_123",
               enqueue?: false
             )

    assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)
    assert {:ok, failed_turn} = TurnLifecycle.fail(scope, running_turn, LLMError.timeout("boom"))

    assert failed_turn.status == "failed"

    refute_enqueued(
      worker: IngestTurnWorker,
      args: %{
        "tenant_id" => scope.tenant_id,
        "memory_chat_turn_id" => failed_turn.id,
        "job_kind" => "agent_memory_ingest_turn"
      }
    )
  end

  test "deadline worker fails stale running turns with a distinct category" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_watchdog_123",
               enqueue?: false
             )

    past_deadline = DateTime.add(DateTime.utc_now(:second), -1, :second)

    assert {:ok, running_turn} =
             turn
             |> Turn.update_changeset(%{
               status: "running",
               public_status: "thinking",
               started_at: DateTime.add(past_deadline, -10, :second),
               deadline_at: past_deadline
             })
             |> Repo.update()

    assert :ok =
             perform_job(TurnDeadlineWorker, %{
               "tenant_id" => scope.tenant_id,
               "chat_turn_id" => running_turn.id
             })

    assert %Turn{status: "failed", error_type: "timeout"} =
             failed_turn =
             Chat.get_turn(scope, running_turn.id)

    assert failed_turn.metadata["failure_category"] == "backend_turn_deadline"
  end

  test "late assistant success does not overwrite same-retry backend deadline failure" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_late_success_123",
               enqueue?: false
             )

    assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

    error =
      LLMError.timeout("Chat turn backend deadline exceeded", %{
        "failure_category" => "backend_turn_deadline"
      })

    assert {:ok, failed_turn} = TurnLifecycle.fail(scope, running_turn, error)
    assert failed_turn.status == "failed"

    assert {:ok, %{message: assistant_message}} =
             Chat.append_assistant_message(scope, session, "Respuesta tardia valida")

    assert {:ok, unchanged_turn} =
             TurnLifecycle.mark_completed(scope, running_turn, assistant_message,
               runtime_warnings: []
             )

    assert unchanged_turn.status == "failed"
    assert unchanged_turn.public_status == "failed"
    assert unchanged_turn.assistant_message_id == nil
    assert unchanged_turn.error_type == "timeout"
    assert unchanged_turn.metadata["failure_category"] == "backend_turn_deadline"
  end

  test "late public progress cannot overwrite terminal failed status" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_late_tool_progress_123",
               enqueue?: false
             )

    assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

    error =
      LLMError.timeout("Chat turn backend deadline exceeded", %{
        "failure_category" => "backend_turn_deadline"
      })

    assert {:ok, failed_turn} = TurnLifecycle.fail(scope, running_turn, error)
    assert failed_turn.status == "failed"
    assert failed_turn.public_status == "failed"

    assert {:ok, unchanged_turn} =
             TurnLifecycle.update_public_status(scope, running_turn, "tool_running")

    assert unchanged_turn.status == "failed"
    assert unchanged_turn.public_status == "failed"
    assert unchanged_turn.metadata["failure_category"] == "backend_turn_deadline"
  end

  test "late assistant success does not overwrite an explicit retry generation" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_retry_generation_123",
               enqueue?: false
             )

    assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

    error =
      LLMError.timeout("Chat turn backend deadline exceeded", %{
        "failure_category" => "backend_turn_deadline"
      })

    assert {:ok, failed_turn} = TurnLifecycle.fail(scope, running_turn, error)
    assert failed_turn.status == "failed"

    assert {:ok, retried_turn} = Chat.retry_widget_turn(scope, session.public_id, turn.public_id)
    assert retried_turn.retry_count == 1
    assert retried_turn.status == "queued"

    assert {:ok, %{message: assistant_message}} =
             Chat.append_assistant_message(
               scope,
               session,
               "Respuesta tardia del intento anterior"
             )

    assert {:ok, unchanged_turn} =
             TurnLifecycle.mark_completed(scope, running_turn, assistant_message,
               runtime_warnings: []
             )

    assert unchanged_turn.status == "queued"
    assert unchanged_turn.retry_count == 1
    assert unchanged_turn.assistant_message_id == nil
  end

  test "workflow steps are ordered and tenant scoped without storing raw prompt text" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "private customer turn",
               client_turn_id: "widget_turn_steps_123"
             )

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 1,
               stage: "compaction",
               status: "succeeded",
               metadata: %{
                 "prompt_budget_mode" => "8k",
                 "summary_id" => 123
               }
             })
             |> Repo.insert()

    assert [%WorkflowStep{} = step] = Chat.list_workflow_steps(scope, turn)
    assert step.step_index == 1
    assert step.stage == "compaction"
    assert step.metadata["prompt_budget_mode"] == "8k"
    refute inspect(step.metadata) =~ "private customer turn"
    assert {:error, :not_found} = Chat.list_workflow_steps(other_scope, turn)
  end
end
