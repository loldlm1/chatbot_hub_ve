defmodule OwnerWidgetChatFixture do
  @moduledoc false
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{ApiKeys, Catalog, Chat, Ecommerce, Providers, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.ProviderTransportFixture, as: Wire

  defmodule HTTP do
    @moduledoc false
    import Plug.Conn
    def init(counter), do: counter

    def call(%{method: "GET", request_path: "/counts"} = conn, counter) do
      conn
      |> put_resp_content_type("application/json")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(200, Jason.encode!(%{loopback_requests: Agent.get(counter, & &1)}))
    end

    def call(%{method: "GET", request_path: "/"} = conn, _) do
      conn
      |> put_resp_content_type("text/html")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(
        200,
        "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>Offline widget fixture</title><body><h1>Simulated shopping companion</h1><div id=\"public-widget\"></div></body></html>"
      )
    end

    def call(%{method: "POST", request_path: "/v1/chat/completions"} = conn, counter) do
      with ["Bearer synthetic-offline-browser-key"] <- get_req_header(conn, "authorization"),
           {:ok, bytes, conn} <-
             read_body(conn, length: 262_144, read_length: 262_144, read_timeout: 5_000),
           {:ok, %{"messages" => messages} = body} <- Jason.decode(bytes),
           true <- is_list(messages) and length(messages) <= 150 do
        Agent.update(counter, &(&1 + 1))
        # The real native engine invokes its read-only catalog tool, then asks
        # the loopback model for the answer. Never record prompt/body contents.
        frames =
          if body["tools"] && not Enum.any?(messages, &(&1["role"] == "tool")) do
            call = %{
              "index" => 0,
              "id" => "fixture_search",
              "type" => "function",
              "function" => %{
                "name" => "search_products",
                "arguments" => Jason.encode!(%{"query" => "producto demostración"})
              }
            }

            [Wire.frame(%{"tool_calls" => [call]}), Wire.frame(%{}, "tool_calls")]
          else
            [
              Wire.frame(%{"content" => "Respuesta sintética "}),
              Wire.frame(%{"content" => "del catálogo."}),
              %{
                "choices" => [],
                "usage" => %{
                  "prompt_tokens" => 12,
                  "completion_tokens" => 3,
                  "total_tokens" => 15
                }
              },
              Wire.frame(%{}, "stop")
            ]
          end

        Process.sleep(150)
        conn |> Wire.sse(frames) |> send_resp()
      else
        _ -> send_resp(conn, 400, "invalid fixture request")
      end
    end

    def call(conn, _), do: send_resp(conn, 404, "not found")
  end

  def start(tenant, origin) do
    unless Mix.env() == :test and
             String.starts_with?(System.fetch_env!("MIX_TEST_PARTITION"), "_frontend_browser_"),
           do: Mix.raise("Owned browser test database required")

    scope = Tenants.scope_for_tenant(tenant)
    # All resources belong to a separate supervised test subtree. No production
    # worker, resolver, endpoint or adapter configuration is changed.
    spec = Supervisor.child_spec({DynamicSupervisor, strategy: :one_for_one}, id: __MODULE__)
    {:ok, supervisor} = Supervisor.start_child(AgenticAssistantPlatformVe.Supervisor, spec)
    {:ok, counter} = DynamicSupervisor.start_child(supervisor, {Agent, fn -> 0 end})

    {:ok, server} =
      DynamicSupervisor.start_child(
        supervisor,
        {Bandit, plug: {HTTP, counter}, ip: {127, 0, 0, 1}, port: 0, startup_log: false}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    fixture_origin = "http://127.0.0.1:#{port}"

    {:ok, cooldown} =
      DynamicSupervisor.start_child(
        supervisor,
        {AgenticAssistantPlatformVe.Providers.Cooldown, name: nil, min_gap_ms: 0}
      )

    for allowed <- [fixture_origin, "http://localhost:3001", "http://localhost:5173"] do
      {:ok, _} = Tenants.add_origin(scope, %{origin: allowed})
    end

    {:ok, key} =
      ApiKeys.create_key(scope, "widget", %{
        name: "Offline browser fixture",
        scopes: ["widget:chat"]
      })

    {:ok, connection} =
      Providers.connect(scope, %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"}, %{
        "api_key" => "synthetic-offline-browser-key"
      })

    {:ok, setting} =
      Ecommerce.create_connection_setting(scope, %{
        name: "Offline catalog fixture",
        provider: "custom",
        base_url: fixture_origin,
        status: "active",
        auth_strategy: "bearer",
        raw_credential: "synthetic-offline-catalog-key"
      })

    product =
      AgenticAssistantPlatformVe.EcommerceFixtures.ecommerce_product(%{
        external_id: "browser-fixture-product",
        name: "Producto de demostración",
        description: "Producto de demostración sintético",
        url: "http://localhost:3001/ve/es/products/codex-ve-browser-fixture",
        image_urls: [],
        price_min: "0",
        price_max: "0",
        in_stock: false,
        purchasable: false
      })

    {:ok, {:inserted, _}} = Catalog.upsert_product(scope, setting, product)

    resolver = fn model ->
      if model.tenant_id == scope.tenant_id and model.connection_id == connection.id and
           model.provider == :openai do
        {:ok,
         %{
           id: connection.id,
           tenant_id: scope.tenant_id,
           provider: :openai,
           auth_mode: :api_key,
           api_key: "synthetic-offline-browser-key",
           base_url: fixture_origin <> "/v1"
         }}
      else
        {:error, :forbidden}
      end
    end

    opts = [
      resolve_connection: resolver,
      cooldown: cooldown,
      use_embeddings: false,
      timeout: 5_000,
      trace: false
    ]

    {:ok, _} = DynamicSupervisor.start_child(supervisor, {Task, fn -> loop(scope, opts) end})

    %{
      widget: %{
        module_url: origin <> "/assets/widget/v2/index.js",
        fixture_origin: fixture_origin,
        api_base: origin <> "/api/v2/chat/conversations",
        widget_token: key.raw_token,
        tenant_public_id: tenant.public_id,
        simulated: true
      }
    }
  end

  defp loop(scope, opts) do
    # The sole dispatch authority is this closed trusted resolver for this owned
    # tenant. Native Oban stays manual; real credentials and external URLs are
    # unreachable. Chat.run_turn owns claim, tools, accounting and durable events.
    Repo.all(
      from t in Turn,
        where: t.tenant_id == ^scope.tenant_id and t.status == "queued",
        order_by: t.id,
        limit: 10
    )
    |> Enum.each(&Chat.run_turn(scope, &1, opts))

    receive do
      :stop -> :ok
    after
      200 -> loop(scope, opts)
    end
  end
end
