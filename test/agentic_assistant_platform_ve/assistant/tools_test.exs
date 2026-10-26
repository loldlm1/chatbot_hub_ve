defmodule AgenticAssistantPlatformVe.Assistant.ToolsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import Mox
  alias AgenticAssistantPlatformVe.Assistant.{ExecutionGuard, Tools}
  alias AgenticAssistantPlatformVe.{Catalog, Ecommerce}
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.Providers.Model
  setup :verify_on_exit!

  setup do
    scope = scope_fixture()

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "fixture"
    }

    {:ok, guard} = ExecutionGuard.open(scope, [model])
    on_exit(fn -> ExecutionGuard.close(guard) end)
    setting = connection_setting_fixture(scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(
        scope,
        setting,
        ecommerce_product(external_id: "synthetic-red", name: "Zapatos rojos", price_min: "4.00")
      )

    %{scope: scope, guard: guard, product: product, setting: setting}
  end

  test "slow local query embeddings leave time for authoritative lexical tool evidence", ctx do
    app = :agentic_assistant_platform_ve
    previous = Application.fetch_env!(app, :rag)

    slow = fn _ ->
      receive do
        :never -> []
      end
    end

    config =
      previous
      |> Keyword.put(:embedding_provider, :bumblebee)
      |> Keyword.put(:bumblebee, Keyword.put(previous[:bumblebee], :serving_name, slow))

    Application.put_env(app, :rag, config)
    on_exit(fn -> Application.put_env(app, :rag, previous) end)

    task =
      Task.async(fn ->
        Tools.execute(ctx.scope, ctx.guard, "search_products", %{"query" => "zapatos rojos"})
      end)

    try do
      assert {:ok, {:ok, %{"products" => [product], "retrieval_mode" => "lexical"}}} =
               Task.yield(task, 5_500)

      assert product["external_id"] == "synthetic-red"
    after
      Task.shutdown(task, :brutal_kill)
    end
  end

  test "only two native read-only tools exist and all model arguments are closed", ctx do
    assert Enum.map(Tools.native(ctx.scope, ctx.guard), &BeamWeaver.Core.Tool.name/1) == [
             "search_products",
             "read_product_facts"
           ]

    for args <- [
          %{"query" => "zapatos", "limit" => 6},
          %{"query" => "zapatos", "tenant_id" => ctx.scope.tenant_id},
          %{"query" => "a"},
          %{"query" => "zapatos", "limit" => 0}
        ] do
      assert {:error, :invalid_tool_call} =
               Tools.execute(ctx.scope, ctx.guard, "search_products", args)
    end

    assert {:error, :invalid_tool_call} = Tools.execute(ctx.scope, ctx.guard, "checkout", %{})

    assert {:error, :forbidden} =
             Tools.execute(scope_fixture(), ctx.guard, "search_products", %{"query" => "zapatos"})
  end

  test "facts require current-turn retrieval evidence and exact current tenant ownership", ctx do
    assert {:error, :forbidden} =
             Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{
               "references" => ["p_#{ctx.product.id}"]
             })

    assert {:ok, %{"products" => [product]}} =
             Tools.execute(ctx.scope, ctx.guard, "search_products", %{"query" => "zapatos rojos"},
               use_embeddings: false
             )

    ref = product["reference"]
    assert is_binary(ref)
    refute Map.has_key?(product, "tenant_id")
    refute inspect(product) =~ "test-ecommerce-access-token"

    assert {:error, :forbidden} =
             Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{
               "references" => ["p_999999999999999999"]
             })

    assert {:ok, _} = Catalog.soft_delete_product(ctx.scope, ctx.setting, ctx.product.external_id)

    assert {:error, :not_found} =
             Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{"references" => [ref]})
  end

  test "live facts preserve false, exact zero, quantity zero, null and timestamps", ctx do
    {:ok, %{"products" => [product]}} =
      Tools.execute(ctx.scope, ctx.guard, "search_products", %{"query" => "zapatos rojos"},
        use_embeddings: false
      )

    expect(Ecommerce.MockProvider, :live_facts, fn connection, ids, opts ->
      assert connection.token =~ "test-ecommerce-access-token"
      assert ids == [%{external_id: "synthetic-red"}]
      assert opts[:receive_timeout] <= 5_000

      {:ok,
       [
         %LiveFact{
           external_id: "synthetic-red",
           price: "0.00",
           currency: "USD",
           in_stock: false,
           purchasable: false,
           available: false,
           available_quantity: 0,
           updated_at: ~U[2026-10-25 00:00:00Z]
         },
         %LiveFact{
           external_id: "unsolicited",
           price: "999.00",
           updated_at: ~U[2026-10-25 00:00:00Z]
         }
       ]}
    end)

    assert {:ok, %{"products" => [fact]}} =
             Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{
               "references" => [product["reference"]]
             })

    assert fact["price"] == "0.00"
    assert fact["in_stock"] == false
    assert fact["available"] == false
    assert fact["purchasable"] == false
    assert fact["available_quantity"] == 0
    assert fact["reference_price"] == nil
    assert fact["updated_at"] == "2026-10-25T00:00:00Z"
    refute inspect(fact) =~ "unsolicited"
    refute inspect(fact) =~ "test-ecommerce-access-token"
    assert {:ok, [citation]} = Tools.citations(ctx.scope, ctx.guard)
    assert citation["price"] == "0.00" and citation["purchasable"] == false

    assert {:ok, _} =
             Tools.execute(ctx.scope, ctx.guard, "search_products", %{"query" => "zapatos rojos"},
               use_embeddings: false
             )

    assert {:ok, [after_search]} = Tools.citations(ctx.scope, ctx.guard)
    assert after_search["price"] == "0.00" and after_search["purchasable"] == false
    assert after_search["reference_price"] == nil
    assert {:error, :forbidden} = Tools.citations(scope_fixture(), ctx.guard)
    {:ok, _} = Catalog.soft_delete_product(ctx.scope, ctx.setting, ctx.product.external_id)
    assert {:ok, []} = Tools.citations(ctx.scope, ctx.guard)
  end

  test "an older live result cannot overwrite newer facts already observed in this turn", ctx do
    {:ok, %{"products" => [product]}} =
      Tools.execute(ctx.scope, ctx.guard, "search_products", %{"query" => "zapatos rojos"},
        use_embeddings: false
      )

    for fact <- [
          %LiveFact{
            external_id: "synthetic-red",
            price: "0.00",
            currency: "USD",
            in_stock: false,
            updated_at: ~U[2026-10-25 01:00:00Z]
          },
          %LiveFact{
            external_id: "synthetic-red",
            price: "9.00",
            currency: "USD",
            in_stock: true,
            updated_at: ~U[2026-10-25 00:00:00Z]
          }
        ] do
      expect(Ecommerce.MockProvider, :live_facts, fn _, _, _ -> {:ok, [fact]} end)
    end

    assert {:ok, _} =
             Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{
               "references" => [product["reference"]]
             })

    assert {:ok, %{"products" => [model_fact]}} =
             Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{
               "references" => [product["reference"]]
             })

    assert model_fact["price"] == "0.00" and model_fact["in_stock"] == false

    assert {:ok, [citation]} = Tools.citations(ctx.scope, ctx.guard)
    assert citation["price"] == "0.00" and citation["in_stock"] == false
  end

  test "unknown live price stays null and catalog ranges remain ranges", ctx do
    {:ok, %{"products" => [product]}} =
      Tools.execute(ctx.scope, ctx.guard, "search_products", %{"query" => "zapatos rojos"},
        use_embeddings: false
      )

    expected =
      AgenticAssistantPlatformVe.RAG.Citation.from_result(
        AgenticAssistantPlatformVe.RAG.ProductResult.new(ctx.product, 0, "test")
      ).price

    assert expected =~ " - "
    assert product["price"] == expected

    expect(Ecommerce.MockProvider, :live_facts, fn _, _, _ ->
      {:ok,
       [%LiveFact{external_id: "synthetic-red", price: nil, updated_at: ~U[2026-10-25 00:00:00Z]}]}
    end)

    {:ok, %{"products" => [fact]}} =
      Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{
        "references" => [product["reference"]]
      })

    assert fact["facts_source"] == "live_facts"
    assert fact["price"] == nil
  end

  test "cancellation during one connection's live facts prevents every later connection wire",
       ctx do
    second = connection_setting_fixture(ctx.scope)

    {:ok, {:inserted, _}} =
      Catalog.upsert_product(
        ctx.scope,
        second,
        ecommerce_product(external_id: "synthetic-second", name: "Zapatos rojos especiales")
      )

    {:ok, %{"products" => products}} =
      Tools.execute(ctx.scope, ctx.guard, "search_products", %{"query" => "zapatos rojos"},
        use_embeddings: false
      )

    assert length(products) == 2
    parent = self()

    stub(Ecommerce.MockProvider, :live_facts, fn _, _, _ ->
      send(parent, :facts_wire)
      ExecutionGuard.cancel(ctx.guard)
      {:ok, []}
    end)

    assert {:error, :cancelled} =
             Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{
               "references" => Enum.map(products, & &1["reference"])
             })

    assert_receive :facts_wire
    refute_receive :facts_wire
  end

  test "facts preserve the same Next storefront URL as retrieval", ctx do
    {:ok, _} =
      Ecommerce.update_connection_setting(ctx.scope, ctx.setting, %{
        metadata: %{"public_storefront_base_url" => "https://next.example/ve/es"}
      })

    {:ok, %{"products" => [product]}} =
      Tools.execute(ctx.scope, ctx.guard, "search_products", %{"query" => "zapatos rojos"},
        use_embeddings: false
      )

    expect(Ecommerce.MockProvider, :live_facts, fn _, _, _ -> {:ok, []} end)

    {:ok, %{"products" => [facts]}} =
      Tools.execute(ctx.scope, ctx.guard, "read_product_facts", %{
        "references" => [product["reference"]]
      })

    assert product["url"] =~ "https://next.example/ve/es/products/"
    assert facts["url"] == product["url"]
  end

  test "live reads use the remaining turn deadline rather than a fresh five seconds", ctx do
    model = %Model{
      tenant_id: ctx.scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "fixture"
    }

    {:ok, guard} = ExecutionGuard.open(ctx.scope, [model], timeout: 1_000)
    on_exit(fn -> ExecutionGuard.close(guard) end)

    {:ok, %{"products" => [product]}} =
      Tools.execute(ctx.scope, guard, "search_products", %{"query" => "zapatos rojos"},
        use_embeddings: false
      )

    parent = self()

    expect(Ecommerce.MockProvider, :live_facts, fn connection, _, opts ->
      send(
        parent,
        {:limits, connection.receive_timeout, connection.connect_timeout, opts[:receive_timeout]}
      )

      {:ok, []}
    end)

    assert {:ok, _} =
             Tools.execute(ctx.scope, guard, "read_product_facts", %{
               "references" => [product["reference"]]
             })

    assert_receive {:limits, receive_ms, connect_ms, option_ms}
    assert receive_ms <= 1_000 and connect_ms <= 1_000 and option_ms <= 1_000
  end
end
