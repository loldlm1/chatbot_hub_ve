defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.KillSwitchTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  test "tenant kill switch blocks gates and activation until cleared" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)
    activation_eval_fixture(runtime_scope, workflow, version, "storefront")

    assert {:ok, kill_switch} =
             AgenticWorkflows.set_activation_kill_switch(
               runtime_scope,
               "storefront",
               "development",
               reason_code: "operator_requested"
             )

    assert kill_switch.public_id =~ ~r/^wfk_/
    assert ArtifactSafety.safe?(kill_switch.metadata)

    status =
      AgenticWorkflows.activation_kill_switch_status(
        runtime_scope,
        "storefront",
        "development"
      )

    assert status["active"] == true
    assert status["gate_mode"] == "disabled_by_kill_switch"

    assert {:ok, gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, "storefront")

    assert gate_decision.decision == "blocked_by_kill_switch"
    assert gate_decision.gate_mode == "disabled_by_kill_switch"

    assert {:error, {:activation_gate_failed, blocked_gate}} =
             AgenticWorkflows.activate_version(runtime_scope, version, "storefront")

    assert blocked_gate["decision"] == "blocked_by_kill_switch"
    assert blocked_gate["reason_codes"] == ["operator_requested"]

    assert {:ok, cleared} =
             AgenticWorkflows.clear_activation_kill_switch(
               runtime_scope,
               "storefront",
               "development"
             )

    assert cleared.status == "cleared"

    status =
      AgenticWorkflows.activation_kill_switch_status(
        runtime_scope,
        "storefront",
        "development"
      )

    assert status["active"] == false

    assert {:ok, assignment} =
             AgenticWorkflows.activate_version(runtime_scope, version, "storefront")

    assert assignment.workflow_version.id == version.id
  end

  test "organization kill switch is scoped independently from tenants" do
    organization = organization_fixture()
    runtime_scope = organization_runtime_scope_fixture(organization)

    assert {:ok, kill_switch} =
             AgenticWorkflows.set_activation_kill_switch(
               organization,
               "organization_catalog",
               "staging",
               rollout_scope: "default",
               reason_code: "operator_requested"
             )

    assert kill_switch.owner_scope_type == "organization"
    assert kill_switch.organization_id == organization.id

    status =
      AgenticWorkflows.activation_kill_switch_status(
        runtime_scope,
        "organization_catalog",
        "staging"
      )

    assert status["active"] == true

    tenant_scope = tenant_runtime_scope_fixture()

    tenant_status =
      AgenticWorkflows.activation_kill_switch_status(
        tenant_scope,
        "storefront",
        "staging"
      )

    assert tenant_status["active"] == false
  end
end
