defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GatePolicyTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GatePolicy

  test "normalizes canonical eval gate policy from compiled workflow JSON" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:ok, policy} = GatePolicy.normalize(version)
    assert policy.required_before_activation
    assert policy.suite_ref == "workflow_eval.planned_tool_answer.required_v1"
    assert policy.runner == "deterministic_shadow"
    assert policy.runner_version == "phase_66"
    assert policy.gate_mode == "metadata_only"
  end

  test "fails closed for missing policy and unsupported runners" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")

    missing_policy =
      runtime_safe_compiled_workflow_fixture()
      |> Map.delete("eval_gate_policy")

    missing_version =
      runtime_safe_workflow_version_fixture(
        runtime_scope,
        workflow,
        compiled_workflow_json: missing_policy
      )

    assert {:error, :missing_required_eval_gate} = GatePolicy.normalize(missing_version)

    unsupported_runner =
      runtime_safe_compiled_workflow_fixture()
      |> put_in(["eval_gate_policy", "runner"], "live_provider")

    unsupported_version =
      runtime_safe_workflow_version_fixture(
        runtime_scope,
        workflow,
        compiled_workflow_json: unsupported_runner
      )

    assert {:error, :unsupported_eval_runner} = GatePolicy.normalize(unsupported_version)
  end
end
