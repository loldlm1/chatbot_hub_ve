defmodule ChatbotHubVe.Chat.Runtime.EvidencePhaseTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.Runtime.EvidencePhase

  test "skips tool evidence when the planner says tools are not required" do
    test_pid = self()

    ops = %{
      complete_workflow_step: fn :scope, :tool_step, "skipped", nil, metadata ->
        send(test_pid, {:complete_step, metadata})
        :ok
      end,
      start_workflow_step: fn :scope, %{locale: "es"}, "tool", metadata ->
        send(test_pid, {:start_step, metadata})
        :tool_step
      end
    }

    assert {:ok, tool_state} =
             EvidencePhase.run(%{
               scope: :scope,
               session: :session,
               user_message: :user_message,
               attrs: %{locale: "es"},
               grounding_context: nil,
               retrieval_trace: nil,
               llm_opts: [],
               workflow_contract: "planned_answer",
               planner_state: %{
                 decision: %{needs_tools: false},
                 attempts: [:planner_attempt]
               },
               ops: ops
             })

    assert tool_state.attempts == [:planner_attempt]
    assert tool_state.tool_messages == []
    assert tool_state.grounding_context == nil
    assert tool_state.tools_evidence == nil
    assert tool_state.candidate_count == 0

    assert_received {:start_step, %{"workflow_contract" => "planned_answer"}}
    assert_received {:complete_step, %{"reason" => "planner_not_required"}}
  end
end
