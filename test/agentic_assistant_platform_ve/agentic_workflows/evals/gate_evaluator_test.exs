defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateEvaluatorTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  test "persists missing-eval gate decisions" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:ok, gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, "storefront",
               environment: "staging",
               rollout_scope: "assignment_live"
             )

    assert gate_decision.decision == "missing_eval"
    assert gate_decision.status == "blocked"
    assert gate_decision.assistant_surface == "storefront"
    assert gate_decision.environment == "staging"
    assert gate_decision.rollout_scope == "assignment_live"
    assert gate_decision.reason_codes == ["required_eval_missing"]
    assert gate_decision.stale == false
    assert ArtifactSafety.safe?(gate_decision.metadata)
  end

  test "passes activation gate with compatible passing eval evidence" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:ok, eval_run} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               version,
               "workflow_eval.planned_tool_answer.required_v1"
             )

    assert {:ok, gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, "storefront")

    assert gate_decision.decision == "passed"
    assert gate_decision.status == "evaluated"
    assert gate_decision.agentic_workflow_eval_run_id == eval_run.id
    assert gate_decision.reason_codes == ["required_eval_passed"]
    assert gate_decision.metadata["comparison"]["mode"] == "thresholds_only"

    assert gate_decision.metadata["comparison"]["eval_trends"]["candidate"][
             "eval_run_public_id"
           ] == eval_run.public_id
  end

  test "fails activation gate when latest compatible eval failed" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    eval_run_fixture(
      runtime_scope,
      workflow,
      version,
      conclusion: "failed",
      passed_case_count: 5,
      failed_case_count: 1,
      report_json: %{
        "conclusion" => "failed",
        "suite_ref" => "workflow_eval.planned_tool_answer.required_v1"
      }
    )

    assert {:ok, gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, "storefront")

    assert gate_decision.decision == "failed"
    assert gate_decision.status == "blocked"
    assert gate_decision.reason_codes == ["required_eval_failed"]
  end

  test "marks gate stale when candidate hashes no longer match eval evidence" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    eval_run_fixture(
      runtime_scope,
      workflow,
      version,
      graph_hash: "old-graph-hash",
      conclusion: "passed",
      report_json: %{
        "conclusion" => "passed",
        "suite_ref" => "workflow_eval.planned_tool_answer.required_v1"
      }
    )

    assert {:ok, gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, "storefront")

    assert gate_decision.decision == "stale_eval"
    assert gate_decision.status == "blocked"
    assert gate_decision.stale
    assert "graph_hash_mismatch" in gate_decision.reason_codes
  end

  test "uses active assignment as comparison baseline" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")

    baseline =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow, version_label: "base")

    candidate =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow, graph_hash: "changed")

    assignment = assignment_fixture(runtime_scope, baseline, "storefront")

    assert {:ok, _eval_run} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               candidate,
               "workflow_eval.planned_tool_answer.required_v1"
             )

    assert {:ok, gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, candidate, "storefront")

    assert gate_decision.decision == "passed"
    assert gate_decision.baseline_assignment_id == assignment.id
    assert gate_decision.metadata["comparison"]["mode"] == "active_assignment"

    assert gate_decision.metadata["comparison"]["baseline_assignment_public_id"] ==
             assignment.public_id
  end
end
