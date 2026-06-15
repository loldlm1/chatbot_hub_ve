defmodule AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshotsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Retention
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshot
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots
  alias AgenticAssistantPlatformVe.Chat.WorkflowStepStore
  alias AgenticAssistantPlatformVe.LLM.Attempts

  @state_hash String.duplicate("a", 64)

  test "creates sanitized snapshots and lists them by turn and attempt tenant-safely" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    turn = turn_fixture(scope, session, "workflow_state_create_123")
    step = WorkflowStepStore.start(scope, [turn: turn], "planner", %{})
    attempt = attempt_fixture(scope, session, turn, "planner", 1)

    assert {:ok, %WorkflowStateSnapshot{} = snapshot} =
             WorkflowStateSnapshots.create(scope, turn, %{
               session: session,
               workflow_step: step,
               llm_attempt: attempt,
               phase: "planner",
               phase_index: 1,
               state_version: "workflow_state_v1",
               state_hash: @state_hash,
               snapshot: %{
                 "planner_decision" => %{
                   "turn_action" => "tool_assessment",
                   "api_key" => "secret-value",
                   "hidden_reasoning" => "private chain of thought",
                   "raw_prompt" => "system prompt with ana@example.com"
                 },
                 "raw_user_text" => "Mi correo es ana@example.com",
                 "tool_results" => [%{"content" => "raw tool result"}],
                 "candidate_count" => 2
               },
               metadata: %{
                 "phase_index" => 1,
                 "provider_prompt" => "raw prompt",
                 "token" => "aapv_wgt_secret"
               }
             })

    assert snapshot.tenant_id == scope.tenant_id
    assert snapshot.chat_session_id == session.id
    assert snapshot.chat_turn_id == turn.id
    assert snapshot.chat_turn_workflow_step_id == step.id
    assert snapshot.llm_attempt_id == attempt.id
    assert snapshot.phase == "planner"
    assert snapshot.expires_at

    assert snapshot.snapshot["candidate_count"] == 2
    assert snapshot.snapshot["raw_user_text"] == "[REDACTED]"
    assert snapshot.snapshot["tool_results"] == "[REDACTED]"
    assert snapshot.snapshot["planner_decision"]["api_key"] == "[REDACTED]"
    assert snapshot.snapshot["planner_decision"]["raw_prompt"] == "[REDACTED]"

    assert snapshot.snapshot["planner_decision"]["hidden_reasoning"] == %{
             "_redacted" => "hidden_reasoning",
             "length" => 24,
             "type" => "string"
           }

    assert snapshot.metadata["provider_prompt"] == "[REDACTED]"
    assert snapshot.metadata["token"] == "[REDACTED]"
    refute inspect(snapshot.snapshot) =~ "ana@example.com"
    refute inspect(snapshot.metadata) =~ "aapv_wgt_secret"

    assert [by_turn] = WorkflowStateSnapshots.list_for_turn(scope, turn)
    assert by_turn.id == snapshot.id
    assert WorkflowStateSnapshots.list_for_turn(other_scope, turn) == []

    assert [by_attempt] = WorkflowStateSnapshots.list_for_attempts(scope, [attempt.id])
    assert by_attempt.id == snapshot.id
    assert WorkflowStateSnapshots.list_for_attempts(other_scope, [attempt.id]) == []
  end

  test "creates organization-owned snapshots and rejects other organization scopes" do
    tenant = tenant_fixture()
    organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant)
    {:ok, runtime_scope} = RuntimeScope.from_organization_assistant(assistant)

    other_organization = organization_fixture()
    {:ok, other_assistant} = Assistants.ensure_default_organization_assistant(other_organization)
    {:ok, other_runtime_scope} = RuntimeScope.from_organization_assistant(other_assistant)

    session = chat_session_fixture(runtime_scope)
    turn = runtime_turn_fixture(runtime_scope, session, "workflow_state_org_123")
    step = WorkflowStepStore.start(runtime_scope, [turn: turn], "planner", %{})
    attempt = attempt_fixture(runtime_scope, session, turn, "planner", 1)

    assert {:ok, %WorkflowStateSnapshot{} = snapshot} =
             WorkflowStateSnapshots.create(
               runtime_scope,
               turn,
               valid_attrs(session: session, workflow_step: step, llm_attempt: attempt)
             )

    assert snapshot.scope_type == "organization"
    assert snapshot.tenant_id == nil
    assert snapshot.organization_id == organization.id
    assert snapshot.assistant_id == assistant.id
    assert snapshot.chat_turn_workflow_step_id == step.id
    assert snapshot.llm_attempt_id == attempt.id

    assert [by_turn] = WorkflowStateSnapshots.list_for_turn(runtime_scope, turn)
    assert by_turn.id == snapshot.id
    assert WorkflowStateSnapshots.list_for_turn(other_runtime_scope, turn) == []

    assert [by_attempt] = WorkflowStateSnapshots.list_for_attempts(runtime_scope, [attempt.id])
    assert by_attempt.id == snapshot.id
    assert WorkflowStateSnapshots.list_for_attempts(other_runtime_scope, [attempt.id]) == []

    assert WorkflowStateSnapshots.latest_for_turn(runtime_scope, turn).id == snapshot.id
    assert WorkflowStateSnapshots.latest_for_turn(other_runtime_scope, turn) == nil
  end

  test "rejects cross-tenant or mismatched linked rows" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    other_session = chat_session_fixture(other_scope)
    turn = turn_fixture(scope, session, "workflow_state_owner_123")
    other_turn = turn_fixture(other_scope, other_session, "workflow_state_other_123")
    step = WorkflowStepStore.start(scope, [turn: turn], "planner", %{})
    other_step = WorkflowStepStore.start(other_scope, [turn: other_turn], "planner", %{})
    attempt = attempt_fixture(scope, session, turn, "planner", 1)
    other_attempt = attempt_fixture(other_scope, other_session, other_turn, "planner", 1)

    assert {:error, :not_found} =
             WorkflowStateSnapshots.create(other_scope, turn, valid_attrs())

    assert {:error, :not_found} =
             WorkflowStateSnapshots.create(scope, turn, valid_attrs(session: other_session))

    assert {:error, :not_found} =
             WorkflowStateSnapshots.create(scope, turn, valid_attrs(workflow_step: other_step))

    assert {:error, :not_found} =
             WorkflowStateSnapshots.create(scope, turn, valid_attrs(llm_attempt: other_attempt))

    assert {:ok, %WorkflowStateSnapshot{}} =
             WorkflowStateSnapshots.create(
               scope,
               turn,
               valid_attrs(session: session, workflow_step: step, llm_attempt: attempt)
             )
  end

  test "returns latest snapshot for a turn tenant-safely" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    turn = turn_fixture(scope, session, "workflow_state_latest_123")

    {:ok, planner_snapshot} =
      WorkflowStateSnapshots.create(
        scope,
        turn,
        valid_attrs(phase: "planner", phase_index: 1, state_hash: String.duplicate("b", 64))
      )

    {:ok, final_snapshot} =
      WorkflowStateSnapshots.create(
        scope,
        turn,
        valid_attrs(
          phase: "final_answer",
          phase_index: 2,
          state_hash: String.duplicate("c", 64)
        )
      )

    assert WorkflowStateSnapshots.latest_for_turn(scope, turn).id == final_snapshot.id
    assert WorkflowStateSnapshots.latest_for_turn(scope, turn.id).id == final_snapshot.id
    assert WorkflowStateSnapshots.latest_for_turn(other_scope, turn) == nil
    refute WorkflowStateSnapshots.latest_for_turn(scope, turn).id == planner_snapshot.id
  end

  test "validates maps and truncates snapshot strings before persistence" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    turn = turn_fixture(scope, session, "workflow_state_bounds_123")
    long_text = String.duplicate("x", 900)

    assert {:error, changeset} =
             WorkflowStateSnapshots.create(
               scope,
               turn,
               valid_attrs(snapshot: "raw prompt text")
             )

    assert "is invalid" in errors_on(changeset).snapshot

    assert {:ok, snapshot} =
             WorkflowStateSnapshots.create(
               scope,
               turn,
               valid_attrs(
                 snapshot: %{"limitation" => long_text},
                 metadata: %{"note" => long_text}
               )
             )

    assert String.length(snapshot.snapshot["limitation"]) == 500
    assert String.length(snapshot.metadata["note"]) == 240
  end

  test "prunes expired snapshots tenant-safely" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    other_session = chat_session_fixture(other_scope)
    turn = turn_fixture(scope, session, "workflow_state_prune_123")
    other_turn = turn_fixture(other_scope, other_session, "workflow_state_prune_other_123")
    cutoff = DateTime.utc_now(:second)

    {:ok, snapshot} =
      WorkflowStateSnapshots.create(
        scope,
        turn,
        valid_attrs(expires_at: DateTime.add(cutoff, -1, :day))
      )

    {:ok, other_snapshot} =
      WorkflowStateSnapshots.create(
        other_scope,
        other_turn,
        valid_attrs(expires_at: DateTime.add(cutoff, -1, :day))
      )

    assert {:ok, 1} =
             WorkflowStateSnapshots.prune_expired(cutoff: cutoff, tenant_id: scope.tenant_id)

    assert Repo.get(WorkflowStateSnapshot, snapshot.id) == nil
    assert Repo.get(WorkflowStateSnapshot, other_snapshot.id)
  end

  test "chat retention run prunes expired workflow state snapshots" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    turn = turn_fixture(scope, session, "workflow_state_retention_123")
    cutoff = DateTime.utc_now(:second)

    {:ok, snapshot} =
      WorkflowStateSnapshots.create(
        scope,
        turn,
        valid_attrs(expires_at: DateTime.add(cutoff, -1, :day))
      )

    assert {:ok, result} = Retention.run(now: cutoff, tenant_id: scope.tenant_id)
    assert result.expired_workflow_state_snapshots == 1
    assert Repo.get(WorkflowStateSnapshot, snapshot.id) == nil
  end

  defp turn_fixture(scope, session, client_turn_id) do
    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "Necesito un producto",
        client_turn_id: client_turn_id,
        enqueue?: false
      )

    turn
  end

  defp runtime_turn_fixture(scope, session, client_turn_id) do
    {:ok, %{turn: turn}} =
      Chat.start_runtime_turn(scope, session.public_id, "Necesito un producto",
        client_turn_id: client_turn_id,
        enqueue?: false
      )

    turn
  end

  defp attempt_fixture(scope, session, turn, workflow_phase, attempt_number) do
    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: turn.user_message_id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: attempt_number,
        input_hash: :crypto.hash(:sha256, "#{workflow_phase}:#{attempt_number}"),
        input_message_count: 4,
        metadata: %{"workflow_phase" => workflow_phase}
      })

    attempt
  end

  defp valid_attrs(overrides \\ []) do
    %{
      phase: "planner",
      phase_index: 1,
      state_version: "workflow_state_v1",
      state_hash: @state_hash,
      snapshot: %{
        "phase_index" => 1,
        "planner_decision" => %{"turn_action" => "tool_assessment"}
      },
      metadata: %{}
    }
    |> Map.merge(Map.new(overrides))
  end
end
