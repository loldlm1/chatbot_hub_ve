defmodule AgenticAssistantPlatformVeWeb.Api.V1.Storefront.SearchControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Tenants

  test "searches tenant catalog with a server-side integration read token", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: raw_token} = integration_key_fixture(scope, scopes: ["integration:catalog:read"])
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _document}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_franela_algodon",
                 name: "Franela basica de algodon",
                 description: "Franela ligera para uso diario en Venezuela",
                 sku: "SKU-FRANELA",
                 currency: "USD",
                 price_min: "8.90",
                 price_max: "8.90",
                 image_urls: ["https://store.example.com/images/franela.jpg"],
                 url: "https://store.example.com/products/franela"
               ),
               enqueue_chunk_index?: false
             )

    conn =
      conn
      |> put_auth(raw_token)
      |> post(~p"/api/v1/storefront/search", %{"query" => "franela algodon"})

    assert %{
             "search" => %{
               "query" => "franela algodon",
               "limit" => 5,
               "result_count" => 1,
               "retrieval_mode" => "lexical"
             },
             "results" => [
               %{
                 "title" => "Franela basica de algodon",
                 "external_id" => "prod_franela_algodon",
                 "sku" => "SKU-FRANELA",
                 "price_usd" => "USD 8.90",
                 "image_url" => "https://store.example.com/images/franela.jpg",
                 "url" => "https://store.example.com/products/franela",
                 "retrieval_mode" => "lexical"
               } = result
             ]
           } = json_response(conn, 200)

    refute Map.has_key?(result, "key")
    refute Map.has_key?(result, "score")

    response_body = response(conn, 200)
    refute response_body =~ raw_token
    refute response_body =~ "tenant_id"
    refute response_body =~ "ecommerce_connection_setting_id"
    refute response_body =~ "metadata"
    refute response_body =~ "prompt_text"
    refute response_body =~ "aapv_int"
  end

  test "returns an empty safe result set when no product matches", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: raw_token} = integration_key_fixture(scope, scopes: ["integration:catalog:read"])
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _document}} =
             Catalog.upsert_product(scope, setting, ecommerce_product(name: "Polo piqué casual"),
               enqueue_chunk_index?: false
             )

    conn =
      conn
      |> put_auth(raw_token)
      |> post(~p"/api/v1/storefront/search", %{"query" => "xylophone nebula"})

    assert %{
             "search" => %{
               "query" => "xylophone nebula",
               "limit" => 5,
               "result_count" => 0,
               "retrieval_mode" => "none"
             },
             "results" => []
           } = json_response(conn, 200)
  end

  test "rejects empty and too-long queries", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: raw_token} = integration_key_fixture(scope, scopes: ["integration:catalog:read"])

    assert conn
           |> put_auth(raw_token)
           |> post(~p"/api/v1/storefront/search", %{"query" => " "})
           |> json_response(422)
           |> get_in(["error", "code"]) == "invalid_query"

    assert build_conn()
           |> put_auth(raw_token)
           |> post(~p"/api/v1/storefront/search", %{"query" => String.duplicate("a", 201)})
           |> json_response(422)
           |> get_in(["error", "code"]) == "query_too_long"
  end

  test "caps oversized limits and rejects invalid limits", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: raw_token} = integration_key_fixture(scope, scopes: ["integration:catalog:read"])
    setting = connection_setting_fixture(scope)

    for index <- 1..6 do
      assert {:ok, {:inserted, _document}} =
               Catalog.upsert_product(
                 scope,
                 setting,
                 ecommerce_product(
                   external_id: "prod_franela_#{index}",
                   name: "Franela demo #{index}",
                   description: "Franela basica de algodon #{index}"
                 ),
                 enqueue_chunk_index?: false
               )
    end

    capped_conn =
      conn
      |> put_auth(raw_token)
      |> post(~p"/api/v1/storefront/search", %{"query" => "franela", "limit" => 99})

    assert json_response(capped_conn, 200)["search"]["limit"] == 5
    assert length(json_response(capped_conn, 200)["results"]) == 5

    assert build_conn()
           |> put_auth(raw_token)
           |> post(~p"/api/v1/storefront/search", %{"query" => "franela", "limit" => 0})
           |> json_response(422)
           |> get_in(["error", "code"]) == "invalid_limit"
  end

  test "rejects wrong token type, insufficient scope, and disabled tenants", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: widget_token} = widget_key_fixture(scope)

    %{raw_token: events_token} =
      integration_key_fixture(scope, scopes: ["integration:catalog:events"])

    %{raw_token: read_token} =
      integration_key_fixture(scope, scopes: ["integration:catalog:read"])

    assert conn
           |> put_auth(widget_token)
           |> post(~p"/api/v1/storefront/search", %{"query" => "franela"})
           |> json_response(401)
           |> get_in(["error", "code"]) == "unauthorized"

    assert build_conn()
           |> put_auth(events_token)
           |> post(~p"/api/v1/storefront/search", %{"query" => "franela"})
           |> json_response(403)
           |> get_in(["error", "code"]) == "insufficient_scope"

    assert {:ok, _tenant} = scope.tenant_id |> Tenants.get_tenant!() |> Tenants.disable_tenant()

    assert build_conn()
           |> put_auth(read_token)
           |> post(~p"/api/v1/storefront/search", %{"query" => "franela"})
           |> json_response(403)
           |> get_in(["error", "code"]) == "forbidden"
  end

  defp put_auth(conn, raw_token) do
    put_req_header(conn, "authorization", "Bearer #{raw_token}")
  end
end
