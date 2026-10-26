defmodule AgenticAssistantPlatformVe.Ecommerce.HttpClientTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Ecommerce.Connection
  alias AgenticAssistantPlatformVe.Ecommerce.Error
  alias AgenticAssistantPlatformVe.Ecommerce.Health
  alias AgenticAssistantPlatformVe.Ecommerce.HttpClient
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.Ecommerce.Policy
  alias AgenticAssistantPlatformVe.Ecommerce.Product
  alias AgenticAssistantPlatformVe.Ecommerce.ProductPage
  alias AgenticAssistantPlatformVe.Ecommerce.Profile
  alias AgenticAssistantPlatformVe.Tenants.Scope

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass, connection: connection(bypass)}
  end

  test "commerce credentials and content never follow a redirect", %{
    bypass: bypass,
    connection: connection
  } do
    owner = self()

    Bypass.expect_once(bypass, "GET", "/agentic-assistant-platform/v1/health", fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "http://127.0.0.1:#{bypass.port}/redirected")
      |> Plug.Conn.resp(302, "")
    end)

    Bypass.stub(bypass, "GET", "/redirected", fn conn ->
      send(owner, :followed_redirect)
      json(conn, 200, %{"status" => "ok"})
    end)

    assert {:error, %Error{type: :bad_status, status: 302}} = HttpClient.health(connection)
    refute_received :followed_redirect
  end

  test "consumes unchanged Spree 6 producer pages, detail and negative live facts", %{
    bypass: bypass,
    connection: connection
  } do
    fixture =
      "test/support/fixtures/ecommerce/spree6_contract.json" |> File.read!() |> Jason.decode!()

    Bypass.expect_once(
      bypass,
      "GET",
      "/agentic-assistant-platform/v1/catalog/products",
      fn conn ->
        assert_bearer_auth(conn)
        conn = Plug.Conn.fetch_query_params(conn)
        assert conn.query_params["updated_after"] == "2026-10-21T00:00:00Z"
        json(conn, 200, fixture["product_page"])
      end
    )

    assert {:ok, page} =
             HttpClient.list_products(connection, updated_after: "2026-10-21T00:00:00Z")

    assert page.contract_version == "2026-05-07"
    assert page.page_size == 2
    refute page.has_more
    assert page.next_cursor == nil
    assert [active, draft] = page.products
    assert active.external_id == "spree_product_420042"
    assert active.variant_ids == ["spree_variant_10"]
    assert active.price_min == "19.99"
    assert active.reference_price_min == nil
    assert active.image_urls == []
    assert draft.status == "draft"

    Bypass.expect_once(
      bypass,
      "GET",
      "/agentic-assistant-platform/v1/catalog/products/spree_product_420042",
      fn conn ->
        assert_bearer_auth(conn)
        json(conn, 200, fixture["reference_product"])
      end
    )

    assert {:ok, reference} = HttpClient.get_product(connection, "spree_product_420042")
    assert reference.currency == "VES"
    assert reference.price_min == "1310.4"
    assert reference.reference_price_min == "12.0"
    assert reference.exchange_rate == "109.2"

    Bypass.expect_once(bypass, "POST", "/agentic-assistant-platform/v1/live-facts", fn conn ->
      assert_bearer_auth(conn)
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["products"] == [%{"external_id" => "spree_product_420042"}]
      json(conn, 200, fixture["live_facts"])
    end)

    assert {:ok, [fact]} = HttpClient.live_facts(connection, [%{external_id: active.external_id}])
    assert fact.in_stock == false
    assert fact.purchasable == false
    assert fact.available_quantity == 0
    assert fact.price == "19.99"
  end

  test "health/2 sends bearer auth and normalizes the health response", %{
    bypass: bypass,
    connection: connection
  } do
    Bypass.expect_once(bypass, "GET", "/agentic-assistant-platform/v1/health", fn conn ->
      assert_bearer_auth(conn)

      json(conn, 200, %{
        "contract_version" => "2026-05-07",
        "status" => "ok",
        "checked_at" => "2026-05-07T00:00:00Z"
      })
    end)

    assert {:ok, %Health{status: "ok"}} = HttpClient.health(connection)
  end

  test "profile/2 returns basic store metadata", %{bypass: bypass, connection: connection} do
    Bypass.expect_once(bypass, "GET", "/agentic-assistant-platform/v1/profile", fn conn ->
      assert_bearer_auth(conn)

      json(conn, 200, %{
        "contract_version" => "2026-05-07",
        "store_id" => "store_123",
        "name" => "Demo Store",
        "url" => "https://store.example.com",
        "locale" => "es-VE",
        "currency" => "USD"
      })
    end)

    assert {:ok, %Profile{} = profile} = HttpClient.profile(connection)
    assert profile.store_id == "store_123"
    assert profile.name == "Demo Store"
    assert profile.contract_version == "2026-05-07"
  end

  test "list_products/2 sends pagination params and preserves pagination context", %{
    bypass: bypass,
    connection: connection
  } do
    Bypass.expect_once(
      bypass,
      "GET",
      "/agentic-assistant-platform/v1/catalog/products",
      fn conn ->
        conn = Plug.Conn.fetch_query_params(conn)

        assert_bearer_auth(conn)
        assert conn.query_params["cursor"] == "cursor_1"
        assert conn.query_params["updated_after"] == "2026-05-07T00:00:00Z"

        json(conn, 200, %{
          "contract_version" => "2026-05-07",
          "products" => [Map.delete(product_payload(), "contract_version")],
          "pagination" => %{
            "next_cursor" => "cursor_2",
            "previous_cursor" => nil,
            "has_more" => true,
            "page_size" => 1,
            "total_count" => 2
          }
        })
      end
    )

    assert {:ok, %ProductPage{} = page} =
             HttpClient.list_products(connection,
               cursor: "cursor_1",
               updated_after: "2026-05-07T00:00:00Z"
             )

    assert page.next_cursor == "cursor_2"
    assert page.has_more
    assert page.page_size == 1
    assert [%Product{external_id: "prod_123"}] = page.products
  end

  test "get_product/3 encodes product ids and maps not found", %{
    bypass: bypass,
    connection: connection
  } do
    Bypass.expect_once(
      bypass,
      "GET",
      "/agentic-assistant-platform/v1/catalog/products/prod%2F123",
      fn conn ->
        assert_bearer_auth(conn)
        json(conn, 404, %{"error" => "not_found"})
      end
    )

    assert {:error, %Error{type: :not_found, status: 404}} =
             HttpClient.get_product(connection, "prod/123")
  end

  test "list_policies/2 normalizes simple policy responses", %{
    bypass: bypass,
    connection: connection
  } do
    Bypass.expect_once(bypass, "GET", "/agentic-assistant-platform/v1/policies", fn conn ->
      assert_bearer_auth(conn)

      json(conn, 200, %{
        "contract_version" => "2026-05-07",
        "policies" => [
          %{
            "type" => "shipping",
            "title" => "Shipping",
            "body" => "Orders ship after confirmation.",
            "updated_at" => "2026-05-07T00:00:00Z"
          }
        ]
      })
    end)

    assert {:ok, [%Policy{type: "shipping"}]} = HttpClient.list_policies(connection)
  end

  test "live_facts/3 posts read-only product identifiers and normalizes volatile facts", %{
    bypass: bypass,
    connection: connection
  } do
    Bypass.expect_once(bypass, "POST", "/agentic-assistant-platform/v1/live-facts", fn conn ->
      assert_bearer_auth(conn)
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)

      assert Jason.decode!(body) == %{
               "contract_version" => "2026-05-07",
               "products" => [%{"external_id" => "prod_123"}, %{"sku" => "FRAN-NEG-M"}]
             }

      response =
        "priv/examples/ecommerce_contract/live_facts_response.json"
        |> File.read!()
        |> Jason.decode!()

      json(conn, 200, response)
    end)

    assert {:ok,
            [
              %LiveFact{
                external_id: "prod_123",
                currency: "VES",
                price: "1310.40",
                reference_currency: "USD",
                reference_price: "12.00"
              }
            ]} =
             HttpClient.live_facts(connection, [
               %{external_id: "prod_123"},
               %{sku: "FRAN-NEG-M"}
             ])
  end

  test "maps authorization failures to typed errors", %{bypass: bypass, connection: connection} do
    Bypass.expect_once(bypass, "GET", "/agentic-assistant-platform/v1/health", fn conn ->
      json(conn, 401, %{"error" => "unauthorized"})
    end)

    assert {:error, %Error{type: :unauthorized, status: 401}} = HttpClient.health(connection)
  end

  test "maps malformed JSON and malformed payloads to typed errors", %{
    bypass: bypass,
    connection: connection
  } do
    Bypass.expect_once(bypass, "GET", "/agentic-assistant-platform/v1/health", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, "{")
    end)

    assert {:error, %Error{type: :invalid_response}} = HttpClient.health(connection)

    Bypass.expect_once(bypass, "GET", "/agentic-assistant-platform/v1/profile", fn conn ->
      json(conn, 200, %{"contract_version" => "2026-05-07"})
    end)

    assert {:error, %Error{type: :malformed_payload}} = HttpClient.profile(connection)
  end

  test "maps receive timeouts to typed timeout errors" do
    connection =
      Connection.new!(
        scope: scope(),
        base_url: silent_tcp_url(),
        token: "aapv_int_test_secret",
        receive_timeout: 5,
        connect_timeout: 100
      )

    assert {:error, %Error{type: :timeout}} = HttpClient.health(connection)
  end

  defp connection(bypass, opts \\ []) do
    Connection.new!(
      [
        scope: scope(),
        base_url: "http://localhost:#{bypass.port}",
        token: "aapv_int_test_secret"
      ] ++ opts
    )
  end

  defp scope do
    %Scope{
      tenant_id: 123,
      tenant_public_id: "ten_abc123",
      status: "active",
      tier: "starter"
    }
  end

  defp assert_bearer_auth(conn) do
    assert ["Bearer aapv_int_test_secret"] = Plug.Conn.get_req_header(conn, "authorization")

    assert Enum.any?(
             Plug.Conn.get_req_header(conn, "accept"),
             &String.contains?(&1, "application/json")
           )
  end

  defp product_payload do
    "priv/examples/ecommerce_contract/product.json"
    |> File.read!()
    |> Jason.decode!()
  end

  defp json(conn, status, payload) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(payload))
  end

  defp silent_tcp_url do
    {:ok, listen_socket} =
      :gen_tcp.listen(0, [
        :binary,
        active: false,
        ip: {127, 0, 0, 1},
        packet: :raw,
        reuseaddr: true
      ])

    {:ok, port} = :inet.port(listen_socket)

    pid =
      spawn(fn ->
        case :gen_tcp.accept(listen_socket) do
          {:ok, socket} ->
            # Keep the peer silent until teardown. A timed close races the
            # client's receive timeout when the suite delays either process.
            receive do
              :close -> :ok
            end

            :gen_tcp.close(socket)

          {:error, _reason} ->
            :ok
        end

        :gen_tcp.close(listen_socket)
      end)

    ExUnit.Callbacks.on_exit(fn ->
      :gen_tcp.close(listen_socket)
      Process.exit(pid, :kill)
    end)

    "http://127.0.0.1:#{port}"
  end
end
