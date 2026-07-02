defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.ScenarioTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Scenario

  test "lists bounded safe planned tool answer scenarios" do
    scenarios = Scenario.list("planned_tool_answer")

    assert Enum.map(scenarios, & &1.id) == [
             "fast_answer",
             "needs_clarification",
             "tool_assessment_success",
             "unauthorized_tool_call",
             "capability_gap",
             "schema_failure"
           ]

    assert Enum.all?(scenarios, &ArtifactSafety.safe?/1)
    refute inspect(scenarios) =~ "raw_prompt"
    refute inspect(scenarios) =~ "provider_response"
    refute inspect(scenarios) =~ "tool_result"
    refute inspect(scenarios) =~ "aapv_"
  end

  test "fetches known scenarios and fails closed for unknown IDs" do
    assert {:ok, scenario} = Scenario.fetch("planned_tool_answer", "fast_answer")
    assert scenario.id == "fast_answer"

    assert {:error, :unknown_simulation_scenario} =
             Scenario.fetch("planned_tool_answer", "missing")

    assert {:error, :unknown_simulation_scenario} =
             Scenario.fetch("unsupported_workflow", "fast_answer")
  end

  test "runtime context uses only allowlisted structured overrides" do
    {:ok, scenario} = Scenario.fetch("planned_tool_answer", "schema_failure")

    context =
      Scenario.runtime_context(scenario,
        scope_kind: "organization",
        allowed_tenant_count: 12,
        terminal_decision_required: true,
        final_answer_validation_status: "strict_json_valid",
        raw_prompt: "do not include"
      )

    assert context[:scope_kind] == "organization"
    assert context[:allowed_tenant_count] == 12
    assert context[:workflow_state_after_tools] == %{"terminal_decision_required" => true}
    assert context[:final_answer_validation] == %{"status" => "strict_json_valid"}
    assert ArtifactSafety.safe?(context)
    refute inspect(context) =~ "do not include"
  end

  test "runtime context drops unsafe override values" do
    {:ok, scenario} = Scenario.fetch("planned_tool_answer", "fast_answer")

    context =
      Scenario.runtime_context(scenario,
        scope_kind: "invalid_scope",
        allowed_tenant_count: 100_000
      )

    refute Map.has_key?(context, :scope_kind)
    refute Map.has_key?(context, :allowed_tenant_count)
    assert ArtifactSafety.safe?(context)
  end
end
