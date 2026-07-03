defmodule AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflowTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler
  alias AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow

  test "fails closed before live provider work when persisted shape is unsupported" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")

    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> put_in(["execution", "hard_limits", "max_tool_rounds"], 30)

    assert {:ok, compiled_workflow} = Compiler.compile(compiled)

    loaded = %{
      assignment: %{public_id: "wfa_test"},
      workflow: workflow,
      workflow_version: %{public_id: "wfv_test", graph_hash: String.duplicate("a", 64)},
      compiled_workflow: compiled_workflow
    }

    assert {:error, %{attempts: [], reason: reason}} =
             AssignmentBackedPlannedWorkflow.run(%{
               loaded_workflow: loaded,
               runtime_adoption_metadata: %{
                 workflow_runtime_source: "assignment",
                 workflow_key: "planned_tool_answer",
                 workflow_version_public_id: "wfv_test",
                 assignment_public_id: "wfa_test",
                 environment: "staging",
                 rollout_scope: "assignment_live",
                 adoption_decision: "selected"
               },
               session: %{public_id: "ses_test"},
               user_message: %{public_id: "msg_test"},
               attrs: [],
               llm_opts: [],
               ops: %{}
             })

    assert reason.type == :provider_unavailable
    assert reason.metadata["runtime_failure"] == "unsupported_workflow_shape"
    assert "unsupported_tool_round_limit" in reason.metadata["shape_issue_codes"]
    assert reason.metadata["agentic_workflow_runtime"]["assignment_public_id"] == "wfa_test"
    refute inspect(reason.metadata) =~ "raw_prompt"
  end
end
