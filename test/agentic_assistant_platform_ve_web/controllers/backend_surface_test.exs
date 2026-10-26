defmodule AgenticAssistantPlatformVeWeb.BackendSurfaceTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  test "health and retained API status stay available" do
    assert get(build_conn(), "/up") |> json_response(200) ==
             %{"status" => "ok", "app" => "agentic_assistant_platform_ve"}

    assert get(build_conn(), "/api/v1/status") |> json_response(200) |> Map.get("api_version") ==
             "v1"
  end

  test "retired routes, live sockets and generated widget assets are unavailable" do
    for {method, path} <- [
          {:get, "/"},
          {:get, "/admin"},
          {:get, "/admin/login"},
          {:get, "/dev/dashboard"},
          {:get, "/dev/mailbox"},
          {:get, "/widget/v1/embed.js"},
          {:get, "/widget/v1/frame"},
          {:get, "/api/v1/widget/config"},
          {:post, "/api/v1/widget/sessions"},
          {:options, "/api/v1/widget/sessions"},
          {:get, "/api/v1/organization_widget/config"},
          {:get, "/assets/js/widget_loader.js"},
          {:get, "/assets/js/widget_frame.js"},
          {:get, "/live/longpoll"}
        ] do
      conn = Phoenix.ConnTest.dispatch(build_conn(), @endpoint, method, path, nil)
      assert json_response(conn, 404) == %{"errors" => %{"detail" => "Not Found"}}
    end
  end

  test "missing routes always have safe JSON errors, including HTML requests" do
    for accept <- [nil, "text/html", "application/json"] do
      conn = build_conn()
      conn = if accept, do: put_req_header(conn, "accept", accept), else: conn

      assert get(conn, "/missing-backend-route") |> json_response(404) ==
               %{"errors" => %{"detail" => "Not Found"}}
    end
  end
end
