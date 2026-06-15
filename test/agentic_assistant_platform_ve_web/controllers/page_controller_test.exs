defmodule AgenticAssistantPlatformVeWeb.PageControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Peace of mind from prototype to production"

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "default-src 'self'"
    assert csp =~ "frame-ancestors 'self'"
    assert csp =~ "connect-src 'self' ws: wss:"
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
  end
end
