defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.ProjectionTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  test "gate summary exposes compact browser-safe eval and gate state" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)
    eval_run = activation_eval_fixture(runtime_scope, workflow, version, "storefront")

    assert {:ok, gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, "storefront")

    summary = AgenticWorkflows.gate_summary(runtime_scope, workflow, version)

    assert summary["activation_allowed"] == true
    assert summary["decision"] == "passed"
    assert summary["eval_run_public_id"] == eval_run.public_id
    assert summary["gate_decision_public_id"] == gate_decision.public_id
    assert summary["required_case_count"] == 6
    assert summary["failed_case_count"] == 0
    assert ArtifactSafety.safe?(summary)
    refute inspect(summary) =~ "report_json"
    refute inspect(summary) =~ "raw_prompt"
  end

  test "missing gate summary fails closed" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    summary = AgenticWorkflows.gate_summary(runtime_scope, workflow, version)

    assert summary["activation_allowed"] == false
    assert summary["decision"] == "missing_eval"
    assert summary["reason_codes"] == ["gate_decision_missing"]
    assert ArtifactSafety.safe?(summary)
  end
end
