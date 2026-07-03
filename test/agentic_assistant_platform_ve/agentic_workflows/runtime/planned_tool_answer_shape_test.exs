defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerShapeTest do
  use ExUnit.Case, async: true

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerShape

  setup do
    {:ok, workflow} = Compiler.compile(runtime_safe_compiled_workflow_fixture())
    %{workflow: workflow}
  end

  test "accepts the supported planned_tool_answer live shape", %{workflow: workflow} do
    assert PlannedToolAnswerShape.validate(workflow) == :ok
  end

  test "rejects arbitrary graph topology expansion", %{workflow: workflow} do
    extra_node = %{List.first(workflow.nodes) | id: "future_arbitrary_node"}
    workflow = %{workflow | nodes: [extra_node | workflow.nodes]}

    assert {:error, issues} = PlannedToolAnswerShape.validate(workflow)
    assert "unsupported_node_set" in issue_codes(issues)
  end

  test "rejects side-effecting or approval-gated tools", %{workflow: workflow} do
    [grant] = workflow.tool_grants
    grant = %{grant | side_effect_class: "write", approval_required: true}
    workflow = %{workflow | tool_grants: [grant]}

    assert {:error, issues} = PlannedToolAnswerShape.validate(workflow)
    assert "approval_required_not_supported" in issue_codes(issues)
    assert "unsupported_tool_side_effect" in issue_codes(issues)
  end

  test "rejects executable memory writes and global tenant search", %{workflow: workflow} do
    workflow =
      workflow
      |> update_in([Access.key!(:context_policy), "agent_memory", "write_executable"], fn _ ->
        true
      end)
      |> update_in(
        [Access.key!(:context_policy), "organization_scope", "allow_global_tenant_search"],
        fn _ -> true end
      )

    assert {:error, issues} = PlannedToolAnswerShape.validate(workflow)
    assert "memory_write_not_supported" in issue_codes(issues)
    assert "global_tenant_search_not_supported" in issue_codes(issues)
  end

  test "rejects missing loop caps", %{workflow: workflow} do
    workflow = %{workflow | hard_limits: Map.delete(workflow.hard_limits, "max_tool_rounds")}

    assert {:error, issues} = PlannedToolAnswerShape.validate(workflow)
    assert "unsupported_tool_round_limit" in issue_codes(issues)
  end

  defp issue_codes(issues), do: Enum.map(issues, & &1.code)
end
