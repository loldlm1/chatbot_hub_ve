defmodule ChatbotHubVeWeb.Admin.ApiKeysLiveTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  alias ChatbotHubVe.ApiKeys
  alias ChatbotHubVe.Audit

  test "creates a widget token with one-time reveal and does not render digests", %{conn: conn} do
    operator = admin_operator_fixture()
    scope = scope_fixture()

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/api-keys")

    refute html =~ "raw-token"

    html =
      render_submit(view, "create_key", %{
        "key" => %{"token_type" => "widget", "name" => "Widget", "scopes" => "widget:chat"}
      })

    assert html =~ "One-time raw token reveal"
    assert html =~ "chv_wgt_"
    assert html =~ "Widget install snippet"
    assert html =~ "/widget/v1/embed.js"
    assert html =~ "data-tenant-public-id=&quot;#{scope.tenant_public_id}&quot;"
    [raw_token] = Regex.run(~r/chv_wgt_[A-Za-z0-9_-]+/, html)
    assert html =~ "data-widget-token=&quot;#{raw_token}&quot;"

    [api_key] = ApiKeys.list_keys(scope)
    refute html =~ api_key.token_digest

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/api-keys")

    refute html =~ raw_token

    [event] = Audit.list_events(tenant_id: scope.tenant_id, action: "admin.api_key.create")
    refute inspect(event.metadata) =~ "chv_wgt_"
    refute inspect(event.metadata) =~ api_key.token_digest
  end

  test "viewer cannot create tokens", %{conn: conn} do
    viewer = viewer_operator_fixture()
    scope = scope_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(viewer)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/api-keys")

    html =
      render_submit(view, "create_key", %{
        "key" => %{"token_type" => "widget", "name" => "Widget", "scopes" => "widget:chat"}
      })

    assert html =~ "This role cannot create"
    assert ApiKeys.list_keys(scope) == []
  end

  test "owner can rotate and revoke integration tokens", %{conn: conn} do
    owner = operator_fixture(role: "owner")
    scope = scope_fixture()
    %{api_key: api_key} = integration_key_fixture(scope)

    {:ok, view, _html} =
      conn
      |> log_in_operator(owner)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/api-keys")

    assert render_click(view, "rotate_key", %{"id" => api_key.id}) =~ "chv_int_"
    assert render_click(view, "revoke_key", %{"id" => api_key.id}) =~ "Token revoked"
  end
end
