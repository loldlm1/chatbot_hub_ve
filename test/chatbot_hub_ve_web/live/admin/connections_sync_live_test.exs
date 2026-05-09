defmodule ChatbotHubVeWeb.Admin.ConnectionsSyncLiveTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  alias ChatbotHubVe.Ecommerce

  test "creates connection settings without raw credentials", %{conn: conn} do
    operator = admin_operator_fixture()
    scope = scope_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/connections")

    html =
      render_submit(view, "create_connection", %{
        "connection" => %{
          "name" => "Spree Store",
          "provider" => "spree_store_ve",
          "base_url" => "https://store.example.com/",
          "status" => "active",
          "auth_strategy" => "bearer",
          "credential_hint" => "server env var",
          "runtime_env_var" => "SPREE_STORE_TOKEN"
        }
      })

    assert html =~ "Connection created"
    [setting] = Ecommerce.list_connection_settings(scope)
    assert setting.base_url == "https://store.example.com"
    assert setting.settings == %{"runtime_env_var" => "SPREE_STORE_TOKEN"}
    refute inspect(setting) =~ "SPREE_STORE_TOKEN"
  end

  test "sync now requires runtime env var metadata and enqueues known worker", %{conn: conn} do
    operator = admin_operator_fixture()
    scope = scope_fixture()

    setting =
      connection_setting_fixture(scope, settings: %{"runtime_env_var" => "SPREE_STORE_TOKEN"})

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/sync-runs")

    assert render_submit(view, "sync_now", %{"sync" => %{"connection_setting_id" => setting.id}}) =~
             "Catalog sync job enqueued"
  end
end
