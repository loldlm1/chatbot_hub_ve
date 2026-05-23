defmodule ChatbotHubVeWeb.Widget.EmbedControllerTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  test "serves the public widget loader with browser-safe headers", %{conn: conn} do
    conn = get(conn, "/widget/v1/embed.js")

    assert response(conn, 200) =~ "ChatbotHubVeWidget"
    assert get_resp_header(conn, "content-type") == ["application/javascript; charset=utf-8"]
    assert get_resp_header(conn, "cache-control") == ["public, max-age=300"]
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "default-src 'self'"
    assert csp =~ "frame-ancestors *"
  end
end
