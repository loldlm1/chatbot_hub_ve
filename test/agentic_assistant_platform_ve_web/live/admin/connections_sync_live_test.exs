defmodule AgenticAssistantPlatformVeWeb.Admin.ConnectionsSyncLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVe.Ecommerce

  test "creates connection settings with encrypted credential without rendering raw token", %{
    conn: conn
  } do
    operator = operator_fixture()
    scope = scope_fixture()
    raw_token = "test-liveview-ecommerce-token"

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/integrations/connections")

    html =
      render_submit(view, "create_connection", %{
        "connection" => %{
          "name" => "Spree Store",
          "provider" => "spree_store_ve",
          "source_store_id" => "spree_store_staging",
          "base_url" => "https://store.example.com/",
          "status" => "active",
          "auth_strategy" => "bearer",
          "credential_hint" => "Spree admin token",
          "raw_credential" => raw_token,
          "runtime_env_var" => ""
        }
      })

    assert html =~ "Connection created"
    refute html =~ raw_token
    [setting] = Ecommerce.list_connection_settings(scope)
    assert setting.base_url == "https://store.example.com"
    assert setting.source_store_id == "spree_store_staging"
    assert setting.settings == %{}
    assert setting.credential_source == "encrypted"
    assert setting.encrypted_credential == nil
    refute inspect(setting) =~ raw_token
  end

  test "sync now enqueues known worker when encrypted credential exists", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    setting = connection_setting_fixture(scope, raw_credential: "test-liveview-sync-token")

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/integrations/sync-runs")

    assert render_submit(view, "sync_now", %{"sync" => %{"connection_setting_id" => setting.id}}) =~
             "Catalog sync job enqueued"
  end
end
