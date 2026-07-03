defmodule AgenticAssistantPlatformVe.Seeds.Phase69DefaultObserveTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Seeds
  alias AgenticAssistantPlatformVe.Tenants

  test "prints a safe default observation summary without audit by default" do
    tenant = tenant_fixture()

    %{runtime_scope: runtime_scope, workflow: workflow, version: version} =
      bootstrap_default!(tenant)

    live_provider_eval_fixture(runtime_scope, workflow, version,
      environment: "staging",
      rollout_scope: "assignment_default"
    )

    assert {:ok, %{phase69_default_observe: summary}} =
             Seeds.phase69_default_observe(
               tenant_public_id: tenant.public_id,
               min_default_turns: 2
             )

    assert summary.seed_contract == "phase69_default_observation"
    assert summary.tenant_public_id == tenant.public_id
    assert summary.workflow_key == "planned_tool_answer"
    assert summary.assignment_public_id =~ "wfa_"
    assert summary.runtime_default == "assignment_default"
    assert summary.deterministic_gate_status == "passed"
    assert summary.live_eval_status == "passed"
    assert summary.observation_status == "insufficient_sample"
    assert summary.default_turn_count == 0
    assert summary.min_default_turns == 2
    assert summary.rollback_recommendation == "hold"
    assert summary.rollback_trigger_codes == ["insufficient_default_sample"]
    assert summary.audit_status == "skipped"
    assert summary.environment == "staging"
    assert summary.rollout_scope == "assignment_default"
    refute inspect(summary) =~ "raw_prompt"
    refute inspect(summary) =~ "token_digest"
    refute inspect(summary) =~ "authorization"
    refute inspect(summary) =~ "provider_response"
    assert Audit.list_events(action: "runtime.agentic_workflow.default_observation") == []
  end

  test "optionally records a safe default observation audit event" do
    tenant = tenant_fixture()

    %{runtime_scope: runtime_scope, workflow: workflow, version: version} =
      bootstrap_default!(tenant)

    live_provider_eval_fixture(runtime_scope, workflow, version,
      environment: "staging",
      rollout_scope: "assignment_default"
    )

    assert {:ok, %{phase69_default_observe: summary}} =
             Seeds.phase69_default_observe(
               tenant_public_id: tenant.public_id,
               min_default_turns: 1,
               audit: true
             )

    assert summary.audit_status == "recorded"
    assert [event] = Audit.list_events(action: "runtime.agentic_workflow.default_observation")
    assert event.tenant_id == runtime_scope.tenant_id
    assert event.target_type == "agentic_workflow_default_observation"
    assert event.target_id == summary.assignment_public_id
    assert event.metadata["runtime_default"] == "assignment_default"
    assert event.metadata["rollback_review"]["recommendation"] == "hold"
    refute inspect(event.metadata) =~ "raw_prompt"
    refute inspect(event.metadata) =~ "token_digest"
    refute inspect(event.metadata) =~ "authorization"
    refute inspect(event.metadata) =~ "provider_response"
  end

  test "refuses unsupported production environment during phase 69" do
    tenant = tenant_fixture()
    bootstrap_default!(tenant)

    assert Seeds.phase69_default_observe(
             tenant_public_id: tenant.public_id,
             environment: "production"
           ) == {:error, :unsupported_environment}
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
