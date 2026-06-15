defmodule AgenticAssistantPlatformVeWeb.HealthControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  test "GET /up returns health status", %{conn: conn} do
    conn = get(conn, ~p"/up")

    assert %{
             "app" => "agentic_assistant_platform_ve",
             "status" => "ok"
           } = json_response(conn, 200)
  end
end
