defmodule AgenticAssistantPlatformVeWeb.Admin.ApiKeysLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  import Ecto.Query

  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Repo

  test "creates a widget token with one-time reveal and does not render digests", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/settings/api-keys")

    refute html =~ "raw-token"

    html =
      render_submit(view, "create_key", %{
        "key" => %{"token_type" => "widget", "name" => "Widget", "scopes" => "widget:chat"}
      })

    assert html =~ "One-time raw token reveal"
    assert html =~ "aapv_wgt_"
    assert html =~ "Widget install snippet"
    assert html =~ "/widget/v1/embed.js"
    assert html =~ "data-tenant-public-id=&quot;#{scope.tenant_public_id}&quot;"
    [raw_token] = Regex.run(~r/aapv_wgt_[A-Za-z0-9_-]+/, html)
    assert html =~ "data-widget-token=&quot;#{raw_token}&quot;"

    [api_key] = ApiKeys.list_keys(scope)
    refute html =~ api_key.token_digest

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/settings/api-keys")

    refute html =~ raw_token

    [event] = Audit.list_events(tenant_id: scope.tenant_id, action: "admin.api_key.create")
    refute inspect(event.metadata) =~ "aapv_wgt_"
    refute inspect(event.metadata) =~ api_key.token_digest
  end

  test "owner can rotate and revoke integration tokens", %{conn: conn} do
    owner = operator_fixture()
    scope = scope_fixture()
    %{api_key: api_key} = integration_key_fixture(scope)

    {:ok, view, _html} =
      conn
      |> log_in_operator(owner)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/settings/api-keys")

    assert render_click(view, "rotate_key", %{"id" => api_key.id}) =~ "aapv_int_"
    assert render_click(view, "revoke_key", %{"id" => api_key.id}) =~ "Token revoked"
  end

  test "rotation failures do not render changeset details", %{conn: conn} do
    owner = operator_fixture()
    scope = scope_fixture()
    %{api_key: api_key} = integration_key_fixture(scope)

    {:ok, view, _html} =
      conn
      |> log_in_operator(owner)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/settings/api-keys")

    invalid_scope = "private:credential:read"

    Repo.update_all(
      from(key in ApiKey, where: key.id == ^api_key.id),
      set: [scopes: [invalid_scope]]
    )

    html = render_click(view, "rotate_key", %{"id" => api_key.id})

    assert html =~ "Could not rotate token."
    refute html =~ invalid_scope
    refute html =~ "contains scopes that are not allowed"
    refute html =~ "Ecto.Changeset"
  end
end
