defmodule ChatbotHubVeWeb.Admin.TenantsLiveTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  alias ChatbotHubVe.Audit
  alias ChatbotHubVe.Tenants

  test "lists tenants and opens tenant details", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Admin Store")
    scope = Tenants.scope_for_tenant(tenant)
    origin_fixture(scope, origin: "https://store.example.com")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants")

    assert html =~ "Admin Store"
    assert html =~ tenant.public_id

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}")

    assert html =~ "Widget origins"
    assert html =~ "https://store.example.com"
  end

  test "viewer can read but cannot mutate tenant details", %{conn: conn} do
    viewer = viewer_operator_fixture()
    tenant = tenant_fixture(name: "Read Only Store")

    {:ok, view, _html} =
      conn
      |> log_in_operator(viewer)
      |> live(~p"/admin/tenants/#{tenant.id}")

    html =
      render_submit(view, "update_tenant", %{
        "tenant" => %{
          "name" => "Changed",
          "status" => "disabled",
          "tier" => "starter",
          "settings_json" => "{}"
        }
      })

    assert html =~ "Viewer role cannot mutate"
    assert Tenants.get_tenant!(tenant.id).name == "Read Only Store"
  end

  test "admin can add and disable origins with audit events", %{conn: conn} do
    operator = admin_operator_fixture()
    tenant = tenant_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}")

    assert render_submit(view, "add_origin", %{
             "origin" => %{"origin" => "https://new.example.com"}
           }) =~
             "https://new.example.com"

    [origin] = Tenants.list_origins(Tenants.scope_for_tenant(tenant))

    assert render_click(view, "disable_origin", %{"id" => origin.id}) =~ "disabled"

    actions =
      Audit.list_events(tenant_id: tenant.id)
      |> Enum.map(& &1.action)

    assert "admin.tenant_origin.add" in actions
    assert "admin.tenant_origin.disable" in actions
  end
end
