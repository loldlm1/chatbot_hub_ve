defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultObserveTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Seeds
  alias AgenticAssistantPlatformVe.Tenants
  alias Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultObserve

  test "prints a safe default observation summary for one tenant" do
    tenant = tenant_fixture()

    %{runtime_scope: runtime_scope, workflow: workflow, version: version} =
      bootstrap_default!(tenant)

    live_provider_eval_fixture(runtime_scope, workflow, version,
      environment: "staging",
      rollout_scope: "assignment_default"
    )

    output =
      capture_io(fn ->
        DefaultObserve.run(["--tenant-public-id", tenant.public_id, "--min-default-turns", "1"])
      end)

    assert output =~ "Phase 69 default observation summary"
    assert output =~ "tenant.public_id: #{tenant.public_id}"
    assert output =~ "workflow.key: planned_tool_answer"
    assert output =~ "runtime.default: assignment_default"
    assert output =~ "default.scope: staging.assignment_default"
    assert output =~ "deterministic_gate.status: passed"
    assert output =~ "live_eval.status: passed"
    assert output =~ "observation.status: insufficient_sample"
    assert output =~ "rollback.recommendation: hold"
    assert output =~ "insufficient_default_sample"
    assert output =~ "audit.status: skipped"
    refute output =~ "raw_token"
    refute output =~ "token_digest"
    refute output =~ "authorization"
    refute output =~ "raw_prompt"
    refute output =~ "provider_response"
  end

  test "records a safe default observation audit event" do
    tenant = tenant_fixture()

    %{runtime_scope: runtime_scope, workflow: workflow, version: version} =
      bootstrap_default!(tenant)

    live_provider_eval_fixture(runtime_scope, workflow, version,
      environment: "staging",
      rollout_scope: "assignment_default"
    )

    capture_io(fn ->
      DefaultObserve.run(["--tenant-public-id", tenant.public_id, "--audit"])
    end)

    assert [event] =
             Audit.list_events(
               tenant_id: runtime_scope.tenant_id,
               action: "runtime.agentic_workflow.default_observation"
             )

    assert event.metadata["runtime_default"] == "assignment_default"
    assert event.metadata["rollout_scope"] == "assignment_default"
    refute inspect(event.metadata) =~ "raw_prompt"
  end

  test "rejects production and invalid options" do
    tenant = tenant_fixture()

    assert_raise Mix.Error, ~r/unsupported_environment/, fn ->
      DefaultObserve.run([
        "--tenant-public-id",
        tenant.public_id,
        "--environment",
        "production"
      ])
    end

    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      DefaultObserve.run(["--unknown-option"])
    end
  end

  defp bootstrap_default!(tenant) do
    assert {:ok, %{phase67_workflow_bootstrap: _summary}} =
             Seeds.phase67_workflow_bootstrap(
               tenant_public_id: tenant.public_id,
               rollout_scope: "assignment_default",
               activate: true
             )

    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    assert [workflow] = AgenticWorkflows.list_workflows(scope, key: "planned_tool_answer")
    assert [version] = AgenticWorkflows.list_versions(scope, workflow)

    %{runtime_scope: runtime_scope, workflow: workflow, version: version}
  end
end
