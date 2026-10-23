defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.OverviewLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  test "renders read-only unknown readiness and links every workspace section", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Overview Tenant")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}")

    assert html =~ "Overview Tenant"
    assert html =~ "Operational readiness is not yet established"
    assert html =~ "Unknown means the system does not yet have enough evidence"
    assert has_element?(view, ~s([data-tenant-overall-health="unknown"]))

    for path <- [
          ~p"/admin/tenants/#{tenant.id}",
          ~p"/admin/tenants/#{tenant.id}/conversations",
          ~p"/admin/tenants/#{tenant.id}/llm-operations",
          ~p"/admin/tenants/#{tenant.id}/knowledge/catalog",
          ~p"/admin/tenants/#{tenant.id}/integrations/connections",
          ~p"/admin/tenants/#{tenant.id}/settings"
        ] do
      assert html =~ path
    end

    refute html =~ "Save tenant"
    refute html =~ "Save widget experience"
    refute html =~ "Widget token"
  end

  test "editable configuration remains on settings", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Settings Tenant")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    assert html =~ "Tenant settings"
    assert html =~ "Widget experience"
    assert html =~ "Save tenant"
    assert html =~ "Save widget experience"
  end
end
