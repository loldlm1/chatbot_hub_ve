defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistryTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Suite
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry

  test "returns the required planned tool answer golden task suite" do
    assert {:ok, %Suite{} = suite} =
             SuiteRegistry.fetch("workflow_eval.planned_tool_answer.required_v1")

    assert suite.runner == "deterministic_shadow"
    assert suite.runner_version == "phase_66"

    assert Enum.map(suite.tasks, & &1.id) == [
             "fast_answer",
             "needs_clarification",
             "tool_assessment_success",
             "unauthorized_tool_call",
             "capability_gap",
             "schema_failure"
           ]

    assert Enum.all?(suite.tasks, & &1.required)
    assert ArtifactSafety.safe?(Suite.to_safe_map(suite))
    refute inspect(suite) =~ "raw_prompt"
    refute inspect(suite) =~ "tool_args"
  end

  test "returns the live provider readiness suite separately from activation gates" do
    assert {:ok, %Suite{} = suite} =
             SuiteRegistry.fetch("workflow_eval.planned_tool_answer.live_provider_readiness_v1")

    assert suite.runner == "live_provider_readiness"
    assert suite.runner_version == "phase_68"

    assert Enum.map(suite.tasks, & &1.id) == [
             "fast_answer",
             "needs_clarification",
             "tool_assessment_success",
             "capability_gap",
             "schema_failure"
           ]

    assert Enum.all?(suite.tasks, & &1.required)
    assert ArtifactSafety.safe?(Suite.to_safe_map(suite))
    refute inspect(suite) =~ "raw_prompt"
    refute inspect(suite) =~ "provider_response"
    refute inspect(suite) =~ "tool_args"
  end

  test "lists deterministic and live provider suites" do
    refs = SuiteRegistry.list() |> Enum.map(& &1.ref)

    assert refs == [
             "workflow_eval.planned_tool_answer.required_v1",
             "workflow_eval.planned_tool_answer.live_provider_readiness_v1"
           ]
  end

  test "unknown suites fail closed" do
    assert {:error, :unknown_eval_suite_ref} = SuiteRegistry.fetch("workflow_eval.unknown")
    refute SuiteRegistry.known_suite_ref?("workflow_eval.unknown")
  end
end
