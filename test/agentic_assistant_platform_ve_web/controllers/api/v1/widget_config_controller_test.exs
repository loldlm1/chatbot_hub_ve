defmodule AgenticAssistantPlatformVeWeb.Api.V1.WidgetConfigControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  test "returns safe tenant widget config with widget auth", %{conn: conn} do
    scope = scope_fixture()
    origin_fixture(scope, origin: "https://store.example.com")
    %{raw_token: raw_token} = widget_key_fixture(scope)

    widget_settings_fixture(scope,
      primary_color: "#1F7A5A",
      launcher_label: "Preguntanos",
      welcome_message: "Hola, te ayudo con la tienda.",
      suggested_prompts: ["Tienen stock?", "Cual recomiendas?"],
      metadata: %{"private" => "hidden"}
    )

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{raw_token}")
      |> put_req_header("origin", "https://store.example.com")
      |> get("/api/v1/widget/config?tenant_public_id=#{scope.tenant_public_id}")

    assert %{"config" => config} = json_response(conn, 200)
    assert config["enabled"] == true
    assert config["primary_color"] == "#1F7A5A"
    assert config["launcher_label"] == "Preguntanos"
    assert config["suggested_prompts"] == ["Tienen stock?", "Cual recomiendas?"]

    refute Map.has_key?(config, "id")
    refute Map.has_key?(config, "tenant_id")
    refute Map.has_key?(config, "metadata")
    refute inspect(config) =~ raw_token
  end

  test "supports iframe parent-origin config requests", %{conn: conn} do
    scope = scope_fixture()
    origin_fixture(scope, origin: "https://store.example.com")
    %{raw_token: raw_token} = widget_key_fixture(scope)

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{raw_token}")
      |> put_req_header("origin", "http://www.example.com")
      |> put_req_header("x-widget-parent-origin", "https://store.example.com")
      |> get("/api/v1/widget/config?tenant_public_id=#{scope.tenant_public_id}")

    assert %{"config" => %{"enabled" => true}} = json_response(conn, 200)
  end

  test "rejects invalid widget auth", %{conn: conn} do
    scope = scope_fixture()
    origin_fixture(scope, origin: "https://store.example.com")

    conn =
      conn
      |> put_req_header("origin", "https://store.example.com")
      |> get("/api/v1/widget/config?tenant_public_id=#{scope.tenant_public_id}")

    assert %{"error" => %{"code" => "unauthorized"}} = json_response(conn, 401)
  end
end
