defmodule AgenticAssistantPlatformVe.AgenticWorkflows.DefaultStorefrontWorkflowTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Repo

  test "ensures the staging default workflow for a trusted tenant runtime scope" do
    tenant = tenant_fixture()
    assert {:ok, runtime_scope} = RuntimeScope.from_tenant(tenant)

    assert {:error, :workflow_not_found} =
             AgenticWorkflows.ensure_default_storefront_workflow(runtime_scope, verify_only: true)

    assert {:ok, summary} =
             AgenticWorkflows.ensure_default_storefront_workflow(runtime_scope, activate: true)

    assert summary.seed_contract == "phase67_planned_tool_answer_workflow_bootstrap"
    assert summary.default_scope_status == "verified"
    assert summary.tenant_public_id == tenant.public_id
    assert summary.workflow_key == "planned_tool_answer"
    assert summary.assignment_status == "activated"
    assert summary.environment == "staging"
    assert summary.rollout_scope == "assignment_default"
    assert summary.graph_hash =~ ~r/^[a-f0-9]{64}$/
    refute inspect(summary) =~ "raw_token"

    assert Repo.aggregate(Assignment, :count) == 1
  end

  test "refuses non-default scopes" do
    tenant = tenant_fixture()
    assert {:ok, runtime_scope} = RuntimeScope.from_tenant(tenant)

    assert AgenticWorkflows.ensure_default_storefront_workflow(runtime_scope,
             environment: "production",
             activate: true
           ) == {:error, :unsupported_environment}

    assert AgenticWorkflows.ensure_default_storefront_workflow(runtime_scope,
             rollout_scope: "assignment_canary",
             activate: true
           ) == {:error, :unsupported_default_scope}
  end

  test "disables the active default assignment without deleting history" do
    tenant = tenant_fixture()
    assert {:ok, runtime_scope} = RuntimeScope.from_tenant(tenant)

    assert {:ok, %{assignment_public_id: assignment_public_id}} =
             AgenticWorkflows.ensure_default_storefront_workflow(runtime_scope, activate: true)

    assert {:ok, summary} = AgenticWorkflows.disable_default_storefront_workflow(runtime_scope)

    assert summary.assignment_public_id == assignment_public_id
    assert summary.assignment_status == "disabled"
    assert summary.environment == "staging"
    assert summary.rollout_scope == "assignment_default"

    assignment = Repo.get_by!(Assignment, public_id: assignment_public_id)
    assert assignment.status == "disabled"
    assert assignment.deactivated_at
    assert assignment.metadata["assignment_status"] == "disabled"
    assert assignment.metadata["source"] == "phase69_default_storefront_workflow"

    assert AgenticWorkflows.active_assignment_summary(runtime_scope, "storefront", "staging",
             rollout_scope: "assignment_default"
           ) == {:error, :not_found}
  end
end
