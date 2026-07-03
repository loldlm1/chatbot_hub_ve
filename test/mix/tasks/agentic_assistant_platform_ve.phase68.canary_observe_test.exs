defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase68.CanaryObserveTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Seeds
  alias AgenticAssistantPlatformVe.Tenants
  alias Mix.Tasks.AgenticAssistantPlatformVe.Phase68.CanaryObserve

  test "prints a safe canary observation summary for one tenant" do
    tenant = tenant_fixture()

    %{runtime_scope: runtime_scope, workflow: workflow, version: version} =
      bootstrap_canary!(tenant)

    live_provider_eval_fixture(runtime_scope, workflow, version,
      environment: "staging",
      rollout_scope: "assignment_canary"
    )

    output =
      capture_io(fn ->
        CanaryObserve.run(["--tenant-public-id", tenant.public_id, "--min-canary-turns", "1"])
      end)

    assert output =~ "Phase 68 canary observation summary"
    assert output =~ "tenant.public_id: #{tenant.public_id}"
    assert output =~ "workflow.key: planned_tool_answer"
    assert output =~ "runtime.default: static_default"
    assert output =~ "canary.scope: staging.assignment_canary"
    assert output =~ "deterministic_gate.status: passed"
    assert output =~ "live_eval.status: passed"
    assert output =~ "observation.status: insufficient_sample"
    assert output =~ "rollback.recommendation: hold"
    assert output =~ "insufficient_canary_sample"
    assert output =~ "audit.status: skipped"
    refute output =~ "raw_token"
    refute output =~ "token_digest"
    refute output =~ "authorization"
    refute output =~ "raw_prompt"
    refute output =~ "provider_response"
  end

  test "rejects invalid options" do
    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      CanaryObserve.run(["--unknown-option"])
    end
  end

  defp bootstrap_canary!(tenant) do
    assert {:ok, %{phase67_workflow_bootstrap: _summary}} =
             Seeds.phase67_workflow_bootstrap(
               tenant_public_id: tenant.public_id,
               rollout_scope: "assignment_canary",
               activate: true
             )

    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    assert [workflow] = AgenticWorkflows.list_workflows(scope, key: "planned_tool_answer")
    assert [version] = AgenticWorkflows.list_versions(scope, workflow)

    %{runtime_scope: runtime_scope, workflow: workflow, version: version}
  end
end
