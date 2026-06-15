defmodule AgenticAssistantPlatformVeWeb.Api.V1.StatusControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  test "GET /api/v1/status returns API status", %{conn: conn} do
    conn = get(conn, ~p"/api/v1/status")

    assert %{
             "api_version" => "v1",
             "app" => "agentic_assistant_platform_ve",
             "first_vertical" => "ecommerce",
             "status" => "ok"
           } = json_response(conn, 200)
  end
end
