defmodule AgenticAssistantPlatformVe.Chat.WorkflowStepStoreTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.Chat.WorkflowStepStore
  alias AgenticAssistantPlatformVe.LLM.Attempts

  test "complete/5 does not link attempts from another scope or turn" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    other_session = chat_session_fixture(other_scope)
    sibling_session = chat_session_fixture(scope)

    turn = turn_fixture(scope, session, "workflow_step_store_main_123")
    other_turn = turn_fixture(other_scope, other_session, "workflow_step_store_other_123")
    sibling_turn = turn_fixture(scope, sibling_session, "workflow_step_store_sibling_123")

    step = WorkflowStepStore.start(scope, [turn: turn], "planner", %{})
    other_attempt = attempt_fixture(other_scope, other_session, other_turn, "planner", 1)
    sibling_attempt = attempt_fixture(scope, sibling_session, sibling_turn, "planner", 1)
    valid_attempt = attempt_fixture(scope, session, turn, "planner", 1)

    assert :ok = WorkflowStepStore.complete(scope, step, "succeeded", other_attempt, %{})
    assert_unchanged(step)

    assert :ok = WorkflowStepStore.complete(scope, step, "succeeded", sibling_attempt, %{})
    assert_unchanged(step)

    assert :ok = WorkflowStepStore.complete(scope, step, "succeeded", valid_attempt, %{})

    reloaded = Repo.get!(WorkflowStep, step.id)
    assert reloaded.status == "succeeded"
    assert reloaded.llm_attempt_id == valid_attempt.id
  end

  defp assert_unchanged(%WorkflowStep{} = step) do
    reloaded = Repo.get!(WorkflowStep, step.id)

    assert reloaded.status == "started"
    assert reloaded.llm_attempt_id == nil
  end

  defp turn_fixture(scope, session, client_turn_id) do
    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "Necesito un producto",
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
end
