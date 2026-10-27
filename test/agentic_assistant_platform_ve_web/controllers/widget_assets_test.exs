defmodule AgenticAssistantPlatformVeWeb.WidgetAssetsTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  test "public native modules and CSS alone allow anonymous CORS reads", %{conn: conn} do
    for file <- ~w(index.js transport.js public_transport.js widget.css) do
      response =
        conn
        |> recycle()
        |> put_req_header("origin", "https://store.example.test")
        |> get("/assets/widget/v2/" <> file)

      assert response.status == 200
      assert get_resp_header(response, "access-control-allow-origin") == ["*"]
      assert get_resp_header(response, "access-control-allow-credentials") == []
      assert get_resp_header(response, "x-content-type-options") == ["nosniff"]
      assert get_resp_header(response, "cache-control") == ["public, max-age=0, must-revalidate"]
      assert get_resp_header(response, "set-cookie") == []
    end
  end

  test "owner assets and unknown/legacy paths do not inherit public widget CORS", %{conn: conn} do
    for path <- [
          "/assets/owner.js",
          "/assets/owner_assistant.js",
          "/owner/login",
          "/api/v1/status",
          "/assets/widget/v2/build.json",
          "/widget/v1/embed.js",
          "/assets/widget/v2/../owner.js"
        ] do
      response =
        conn |> recycle() |> put_req_header("origin", "https://foreign.example.test") |> get(path)

      assert get_resp_header(response, "access-control-allow-origin") == []
    end
  end
end
