defmodule AgenticAssistantPlatformVeWeb.Widget.FrameControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  test "renders the iframe shell without exposing tokens", %{conn: conn} do
    scope = scope_fixture()
    origin_fixture(scope, origin: "https://store.example.com")

    conn = get(conn, "/widget/v1/frame?tenant_public_id=#{scope.tenant_public_id}")
    html = html_response(conn, 200)

    assert html =~ "aapv-widget-root"
    assert html =~ scope.tenant_public_id
    assert html =~ "/assets/js/widget_frame.js"
    assert html =~ "/assets/css/widget.css"
    refute html =~ "aapv_wgt_"

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "frame-ancestors"
    assert csp =~ "https://store.example.com"
    assert csp =~ "img-src 'self' https: data: https://store.example.com"
    assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    assert get_resp_header(conn, "x-permitted-cross-domain-policies") == ["none"]
  end

  test "keeps inactive tenant origins out of iframe CSP", %{conn: conn} do
    scope = scope_fixture()
    origin_fixture(scope, origin: "https://active.example.com")
    origin_fixture(scope, origin: "http://inactive.example.com", status: "disabled")

    conn = get(conn, "/widget/v1/frame?tenant_public_id=#{scope.tenant_public_id}")

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "img-src 'self' https: data: https://active.example.com"
    assert csp =~ "frame-ancestors 'self' https://active.example.com"
    refute csp =~ "http://inactive.example.com"
  end

  test "uses restrictive CSP defaults for unknown tenants", %{conn: conn} do
    conn = get(conn, "/widget/v1/frame?tenant_public_id=ten_missing")

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "img-src 'self' https: data:"
    assert csp =~ "frame-ancestors 'self'"
    refute csp =~ "http:"
  end

  test "renders safe preview config for admin preview mode", %{conn: conn} do
    scope = scope_fixture()

    widget_settings_fixture(scope,
      launcher_label: "Vista previa",
      metadata: %{"private" => "hidden"}
    )

    conn = get(conn, "/widget/v1/frame?tenant_public_id=#{scope.tenant_public_id}&preview=true")
    html = html_response(conn, 200)

    assert html =~ "data-preview=\"true\""
    assert html =~ "Vista previa"
    refute html =~ "private"
    refute html =~ "hidden"
  end
end
