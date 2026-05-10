defmodule ChatbotHubVeWeb.Widget.FrameControllerTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  test "renders the iframe shell without exposing tokens", %{conn: conn} do
    scope = scope_fixture()
    origin_fixture(scope, origin: "https://store.example.com")

    conn = get(conn, "/widget/v1/frame?tenant_public_id=#{scope.tenant_public_id}")
    html = html_response(conn, 200)

    assert html =~ "chv-widget-root"
    assert html =~ scope.tenant_public_id
    assert html =~ "/assets/js/widget_frame.js"
    assert html =~ "/assets/css/widget.css"
    refute html =~ "chv_wgt_"

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "frame-ancestors"
    assert csp =~ "https://store.example.com"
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
