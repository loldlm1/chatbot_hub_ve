defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.BudgetEstimateTest do
  use ExUnit.Case, async: true

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.BudgetEstimate

  test "projects complete approximate budget metadata without pricing lookup" do
    compiled_json =
      runtime_safe_compiled_workflow_fixture(%{
        "source_manifest" => %{
          "token_budget" => %{"input_estimate" => 1200, "output_estimate" => 400},
          "cost_budget" => %{"policy" => "bounded_preview", "max_micros" => 2500},
          "deadline_ms" => 15_000
        }
      })

    {:ok, workflow} = Runtime.compile(compiled_json)
    state = State.new(hard_limits: workflow.hard_limits) |> State.increment_llm_attempts(2)
    trace = Trace.new() |> Trace.add("node_enter", %{"node_id" => "planner_initial"})

    estimate = BudgetEstimate.estimate(workflow, %{state: state}, trace)

    assert estimate.approximate? == true
    assert estimate.pricing_lookup == "not_queried"
    assert estimate.gate_decision == "not_applicable"
    assert estimate.token_budget["input_estimate"] == 1200
    assert estimate.cost_budget["max_micros"] == 2500
    assert estimate.deadline_ms == 15_000
    assert estimate.selected_path.llm_attempts_used == 2
    assert ArtifactSafety.safe?(estimate)
  end

  test "uses unknown values for missing budget metadata" do
    {:ok, workflow} = Runtime.compile(runtime_safe_compiled_workflow_fixture())

    estimate = BudgetEstimate.estimate(workflow, %{}, Trace.new())

    assert estimate.token_budget == %{"status" => "unknown"}
    assert estimate.cost_budget == %{"status" => "unknown"}
    assert estimate.deadline_ms == "unknown"
    assert estimate.hard_limits.max_llm_attempts_per_turn == 7
    assert ArtifactSafety.safe?(estimate)
  end

  test "redacts unsafe budget metadata" do
    compiled_json =
      runtime_safe_compiled_workflow_fixture(%{
        "source_manifest" => %{
          "token_budget" => %{"token" => "aapv_adm_DO_NOT_RENDER"}
        }
      })

    {:ok, workflow} = Runtime.compile(runtime_safe_compiled_workflow_fixture())
    workflow = %{workflow | source_manifest: compiled_json["source_manifest"]}

    estimate = BudgetEstimate.estimate(workflow, %{}, Trace.new())

    assert estimate.token_budget == %{"status" => "unknown"}
    refute inspect(estimate) =~ "aapv_adm_DO_NOT_RENDER"
    assert ArtifactSafety.safe?(estimate)
  end
end
