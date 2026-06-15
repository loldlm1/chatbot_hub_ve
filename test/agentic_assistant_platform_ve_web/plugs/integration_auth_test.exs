defmodule AgenticAssistantPlatformVeWeb.Plugs.IntegrationAuthTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVeWeb.Plugs.IntegrationAuth

  test "assigns trusted tenant scope and integration key for valid tokens", %{conn: conn} do
    scope = scope_fixture()
    %{api_key: api_key, raw_token: raw_token} = integration_key_fixture(scope)

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{raw_token}")
      |> IntegrationAuth.call(scopes: ["integration:catalog:events"])

    refute conn.halted
    assert conn.assigns.tenant_scope.tenant_id == scope.tenant_id
    assert conn.assigns.integration_api_key.id == api_key.id
  end

  test "rejects missing, wrong type, revoked, and insufficient scope tokens", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: widget_token} = widget_key_fixture(scope)
    %{api_key: revoked_key, raw_token: revoked_token} = integration_key_fixture(scope)

    %{raw_token: read_token} =
      integration_key_fixture(scope, scopes: ["integration:catalog:read"])

    assert {:ok, _revoked_key} =
             AgenticAssistantPlatformVe.ApiKeys.revoke_key(scope, revoked_key.id)

    assert conn |> IntegrationAuth.call(scopes: ["integration:catalog:events"]) |> response(401)

    assert conn
           |> recycle()
           |> put_req_header("authorization", "Bearer #{widget_token}")
           |> IntegrationAuth.call(scopes: ["integration:catalog:events"])
           |> response(401)

    assert conn
           |> recycle()
           |> put_req_header("authorization", "Bearer #{revoked_token}")
           |> IntegrationAuth.call(scopes: ["integration:catalog:events"])
           |> response(401)

    assert conn
           |> recycle()
           |> put_req_header("authorization", "Bearer #{read_token}")
           |> IntegrationAuth.call(scopes: ["integration:catalog:events"])
           |> response(403)
  end
end
