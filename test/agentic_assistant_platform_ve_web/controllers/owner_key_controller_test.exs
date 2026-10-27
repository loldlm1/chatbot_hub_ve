defmodule AgenticAssistantPlatformVeWeb.OwnerKeyControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  import AgenticAssistantPlatformVeWeb.OwnerConnHelpers
  alias AgenticAssistantPlatformVe.{Accounts, ApiKeys, Tenants}

  setup do
    owner = operator_fixture()
    tenant = tenant_fixture()

    %{
      owner: owner,
      tenant: tenant,
      conn: owner_login(owner),
      base: "/owner/stores/#{tenant.public_id}"
    }
  end

  test "raw key is disclosed only in immediate CSRF-protected JSON", ctx do
    conn =
      owner_json(ctx.conn, ctx.base <> "/keys", %{
        "name" => "Browser key",
        "purpose" => "widget_chat",
        "expires_at" => ""
      })

    data = json_response(conn, 201)
    assert is_binary(data["raw_token"])
    assert data["key"]["purpose"] == "widget_chat"
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    refute inspect(get_session(conn)) =~ data["raw_token"]
    page = owner_page(ctx.conn, ctx.base <> "/setup")
    refute html_response(page, 200) =~ data["raw_token"]
    refute page.resp_body =~ "token_digest"
  end

  test "rotation leaves old key valid until explicit revoke", ctx do
    scope = Tenants.scope_for_tenant(ctx.tenant)
    {:ok, key} = ApiKeys.create_key(scope, "widget", %{name: "Old key"})
    rotated = owner_json(ctx.conn, ctx.base <> "/keys/#{key.api_key.id}/rotate", %{})
    assert json_response(rotated, 201)["key"]["id"] != key.api_key.id
    assert ApiKeys.get_key(scope, key.api_key.id).status == "active"
    revoked = owner_json(ctx.conn, ctx.base <> "/keys/#{key.api_key.id}/revoke", %{})
    assert json_response(revoked, 200)["key"]["status"] == "revoked"
  end

  test "stale owner JSON actions return denial rather than sign-in HTML", ctx do
    {:ok, _} = Accounts.disable_user(ctx.owner)

    conn =
      owner_json(ctx.conn, ctx.base <> "/keys", %{"name" => "Denied", "purpose" => "widget_chat"})

    assert json_response(conn, 401)["error"]["code"] == "unauthorized"
  end

  test "JSON key actions cannot bypass CSRF", ctx do
    conn =
      ctx.conn
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> put_req_header("accept", "application/json")
      |> put_req_header("content-type", "application/json")
      |> post(
        ctx.base <> "/keys",
        Jason.encode!(%{"name" => "Denied", "purpose" => "widget_chat"})
      )

    assert conn.status == 403
    assert json_response(conn, 403)["error"]["code"] == "forbidden"
    assert ApiKeys.list_keys(Tenants.scope_for_tenant(ctx.tenant)) == []
  end

  test "oversized private JSON fails before a key or unsafe reflection", ctx do
    conn =
      owner_json(ctx.conn, ctx.base <> "/keys", %{
        "name" => String.duplicate("q", 20_000),
        "purpose" => "widget_chat"
      })

    assert json_response(conn, 413)["error"]["code"] == "request_too_large"
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    refute conn.resp_body =~ "qqqqq"
    assert ApiKeys.list_keys(Tenants.scope_for_tenant(ctx.tenant)) == []
  end
end
