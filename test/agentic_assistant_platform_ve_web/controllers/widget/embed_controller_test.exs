defmodule AgenticAssistantPlatformVeWeb.Widget.EmbedControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVe.Assistants

  test "serves the public widget loader with browser-safe headers", %{conn: conn} do
    conn = get(conn, "/widget/v1/embed.js")

    assert response(conn, 200) =~ "AgenticAssistantPlatformVeWidget"
    assert response(conn, 200) =~ "organizationPublicId"
    assert response(conn, 200) =~ "organization_public_id"
    refute response(conn, 200) =~ "widget_token="
    assert get_resp_header(conn, "content-type") == ["application/javascript; charset=utf-8"]
    assert get_resp_header(conn, "cache-control") == ["public, max-age=300"]
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "default-src 'self'"
    assert csp =~ "frame-ancestors *"
  end

  test "renders organization frame attributes and origin-scoped CSP", %{conn: conn} do
    organization = organization_fixture()
    organization_origin_fixture(organization, origin: "https://mall.example.com")
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)

    conn =
      get(
        conn,
        "/widget/v1/frame?widget_kind=organization&organization_public_id=#{organization.public_id}&assistant_public_id=#{assistant.public_id}"
      )

    html = response(conn, 200)
    assert html =~ "Agentic Assistant Platform Widget"
    assert html =~ ~s(data-widget-kind="organization")
    assert html =~ ~s(data-organization-public-id="#{organization.public_id}")
    assert html =~ ~s(data-assistant-public-id="#{assistant.public_id}")
    refute html =~ "widget_token"

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "frame-ancestors 'self' https://mall.example.com"
  end

  test "preserves tenant frame attributes", %{conn: conn} do
    scope = scope_fixture()
    origin_fixture(scope, origin: "https://store.example.com")

    conn = get(conn, "/widget/v1/frame?tenant_public_id=#{scope.tenant_public_id}")

    html = response(conn, 200)
    assert html =~ ~s(data-widget-kind="tenant")
    assert html =~ ~s(data-tenant-public-id="#{scope.tenant_public_id}")
    assert html =~ ~s(data-organization-public-id="")

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "frame-ancestors 'self' https://store.example.com"
  end
end
