defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.ComparisonTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Comparison

  test "builds thresholds-only comparison when no active assignment exists" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:ok, comparison} = Comparison.build(version, nil)
    assert comparison["mode"] == "thresholds_only"
    assert comparison["candidate_version_public_id"] == version.public_id
    assert ArtifactSafety.safe?(comparison)
  end

  test "builds active assignment comparison without raw artifacts" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")

    baseline =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow, version_label: "base")

    candidate =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow, graph_hash: "changed")

    assignment = assignment_fixture(runtime_scope, baseline, "storefront")
    eval_run = eval_run_fixture(runtime_scope, workflow, candidate)

    assert {:ok, comparison} =
             Comparison.build(candidate, assignment, candidate_eval_run: eval_run)

    assert comparison["mode"] == "active_assignment"
    assert comparison["baseline_assignment_public_id"] == assignment.public_id
    assert comparison["baseline_version_public_id"] == baseline.public_id
    assert comparison["candidate_version_public_id"] == candidate.public_id
    assert comparison["changed_graph_hash"] == true
    assert comparison["activation_changes"]["schema_refs"]["changed_count"] == 0
    assert comparison["eval_trends"]["candidate"]["eval_run_public_id"] == eval_run.public_id
    assert is_map(comparison["diff_summary"])
    assert ArtifactSafety.safe?(comparison)
    refute inspect(comparison) =~ "raw_prompt"
  end
end
