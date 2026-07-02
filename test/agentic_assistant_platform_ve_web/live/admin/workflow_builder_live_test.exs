defmodule AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilderLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.Tenants

  test "redirects unauthenticated tenant builder access", %{conn: conn} do
    tenant = tenant_fixture()

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(conn, ~p"/admin/tenants/#{tenant.id}/workflows")
  end

  test "renders tenant workflow builder empty state", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Builder Empty Store")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows")

    assert has_element?(view, "h1", "Agentic workflows")
    assert html =~ "Builder Empty Store"
    assert html =~ "No agentic workflows have been created for this owner"
    assert html =~ "No active workflow assignment exists"
    assert html =~ "Workflows"
  end

  test "renders tenant workflow list, versions, and active assignment without other tenants", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Builder Store")
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(scope, key: "planned_tool_answer", name: "Storefront Builder")
    version = workflow_version_fixture(scope, workflow, version_label: "Initial storefront")
    assignment_fixture(runtime_scope, version, "storefront")

    other_scope = scope_fixture(name: "Other Builder Store")
    other_workflow = workflow_fixture(other_scope, key: "other_workflow", name: "Other Workflow")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows")

    assert has_element?(view, "[data-workflow-list]")
    assert html =~ "Storefront Builder"
    assert html =~ "Initial storefront"
    assert html =~ "Active assignment"
    assert html =~ runtime_scope.assistant_public_id
    refute html =~ other_workflow.name

    html =
      render_patch(
        view,
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert html =~ version.public_id
  end

  test "renders organization workflow list and active catalog assignment without tenant workflows",
       %{
         conn: conn
       } do
    operator = operator_fixture()
    organization = organization_fixture(name: "Builder Mall")
    runtime_scope = organization_runtime_scope_fixture(organization)

    workflow =
      organization_workflow_fixture(organization,
        key: "organization_catalog_router",
        name: "Organization Catalog Router"
      )

    version = workflow_version_fixture(organization, workflow, version_label: "Org catalog v1")
    assignment_fixture(runtime_scope, version, "organization_catalog")

    tenant_scope = scope_fixture(name: "Tenant Not In Org Builder")
    tenant_workflow = workflow_fixture(tenant_scope, name: "Tenant Workflow")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}/workflows")

    assert has_element?(view, "h1", "Agentic workflows")
    assert html =~ "Builder Mall"
    assert html =~ "Organization Catalog Router"
    assert html =~ "Org catalog v1"
    assert html =~ runtime_scope.assistant_public_id
    refute html =~ tenant_workflow.name
  end

  test "invalid workflow query params fall back inside the same owner", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "fallback_workflow", name: "Fallback Workflow")
    version = workflow_version_fixture(scope, workflow)

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows?workflow=wf_missing&version=wfv_missing")

    assert html =~ "Fallback Workflow"
    assert html =~ version.public_id
  end
end
