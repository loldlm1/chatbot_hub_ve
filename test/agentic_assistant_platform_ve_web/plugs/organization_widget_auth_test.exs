defmodule AgenticAssistantPlatformVeWeb.Plugs.OrganizationWidgetAuthTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVeWeb.Plugs.OrganizationWidgetAuth

  test "assigns organization runtime scope for valid widget credentials", %{conn: _conn} do
    organization = organization_fixture()
    organization_origin_fixture(organization, origin: "https://mall.example.com")

    %{widget_key: widget_key, raw_token: raw_token} =
      organization_widget_key_fixture(organization)

    conn =
      build_conn(:get, "/organization-widget?organization_public_id=#{organization.public_id}")
      |> fetch_query_params()
      |> put_req_header("authorization", "Bearer #{raw_token}")
      |> put_req_header("x-widget-parent-origin", "https://mall.example.com")
      |> OrganizationWidgetAuth.call([])

    refute conn.halted
    assert conn.assigns.organization_public_id == organization.public_id
    assert conn.assigns.organization_widget_key_id == widget_key.id
    assert conn.assigns.organization_widget_origin == "https://mall.example.com"
    assert conn.assigns.assistant_runtime_scope.scope_type == "organization"
    assert conn.assigns.assistant_runtime_scope.organization_id == organization.id
  end

  test "returns safe unauthorized JSON without leaking token material", %{conn: _conn} do
    organization = organization_fixture()
    organization_origin_fixture(organization, origin: "https://mall.example.com")
    %{raw_token: raw_token} = organization_widget_key_fixture(organization)

    conn =
      build_conn(:get, "/organization-widget?organization_public_id=#{organization.public_id}")
      |> fetch_query_params()
      |> put_req_header("authorization", "Bearer #{raw_token}bad")
      |> put_req_header("x-widget-parent-origin", "https://mall.example.com")
      |> OrganizationWidgetAuth.call([])

    assert conn.halted
    assert json_response(conn, 401)["error"]["code"] == "unauthorized"
    refute conn.resp_body =~ raw_token
    refute conn.resp_body =~ "token_digest"
    refute conn.resp_body =~ "aap_org_wgt_"
  end
end
