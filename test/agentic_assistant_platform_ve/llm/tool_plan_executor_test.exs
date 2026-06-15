defmodule AgenticAssistantPlatformVe.LLM.ToolPlanExecutorTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  import Mox

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.LLM.ToolPlanExecutor

  setup :verify_on_exit!

  test "search discoveries are enriched server-side before the final grounding context" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope, raw_credential: "live-facts-tool-plan-token")

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_martillo_phase22",
                 name: "Martillo fase 22",
                 description: "Martillo de uso general para carpinteria"
               )
             )

    tool_plan = [
      %{tool: "search_products", arguments: %{"query" => "martillo", "limit" => 1}}
    ]

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn connection,
                                                                              products,
                                                                              _opts ->
      assert connection.token == "live-facts-tool-plan-token"
      assert [%{external_id: "prod_martillo_phase22"}] = products

      {:ok,
       [
         %LiveFact{
           external_id: "prod_martillo_phase22",
           sku: "SKU-prod_martillo_phase22",
           in_stock: true,
           purchasable: true,
           available: true,
           currency: "USD",
           price: "22.00",
           updated_at: ~U[2026-05-17 00:00:00Z]
         }
       ]}
    end)

    assert {:ok, result} =
             ToolPlanExecutor.execute(scope, nil, tool_plan,
               use_embeddings: false,
               live_facts: %{setting: setting}
             )

    assert result.tool_names == ["search_products", "get_product_context", "get_live_facts"]
    assert result.failed_tool_count == 0
    assert result.tool_result_count == 1
    assert result.grounding_context.live_facts_status == "succeeded"

    assert Enum.map(result.tool_results, & &1["tool"]) == [
             "search_products",
             "get_product_context",
             "get_live_facts"
           ]

    assert [%{external_id: "prod_martillo_phase22", price: "22.00"}] =
             result.grounding_context.citations
  end

  test "search_catalog applies explicit price filters and ranking server-side" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    for {external_id, name, price} <- [
          {"prod_hammer_budget", "Martillo economico", "9.50"},
          {"prod_hammer_premium", "Martillo premium", "22.00"}
        ] do
      assert {:ok, {:inserted, _product}} =
               Catalog.upsert_product(
                 scope,
                 setting,
                 ecommerce_product(
                   external_id: external_id,
                   name: name,
                   description: "Martillo para uso domestico",
                   currency: "USD",
                   price_min: price,
                   price_max: price
                 ),
                 enqueue_chunk_index?: false
               )
    end

    tool_plan = [
      %{
        tool: "search_catalog",
        arguments: %{
          "query" => "martillo",
          "limit" => 5,
          "price_filter" => %{
            "operator" => "lt",
            "amount" => "15",
            "currency" => "USD",
            "currency_source" => "explicit"
          },
          "ranking_strategy" => "cheapest",
          "required_evidence" => ["product_match", "price"]
        }
      }
    ]

    assert {:ok, result} = ToolPlanExecutor.execute(scope, nil, tool_plan, use_embeddings: false)

    assert result.tool_names == ["search_catalog", "get_product_context"]
    assert result.grounding_context.metadata["evidence_status"] == "partial"
    assert [%{external_id: "prod_hammer_budget"}] = result.grounding_context.citations
  end

  test "organization runtime search reads only knowledge-scope tenant products" do
    tenant = tenant_fixture()
    allowed_scope = AgenticAssistantPlatformVe.Tenants.scope_for_tenant(tenant)

    allowed_setting =
      connection_setting_fixture(allowed_scope,
        raw_credential: "org-live-facts-token-123456"
      )

    blocked_scope = scope_fixture()
    blocked_setting = connection_setting_fixture(blocked_scope)

    organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant)
    {:ok, runtime_scope} = RuntimeScope.from_organization_assistant(assistant)

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               allowed_scope,
               allowed_setting,
               ecommerce_product(
                 external_id: "prod_org_allowed_shoes",
                 name: "Zapatos rojos organizacion",
                 description: "Zapatos rojos para correr",
                 currency: "USD",
                 price_min: "30.00",
                 price_max: "30.00"
               ),
               enqueue_chunk_index?: false
             )

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               blocked_scope,
               blocked_setting,
               ecommerce_product(
                 external_id: "prod_org_blocked_shoes",
                 name: "Zapatos rojos fuera de organizacion",
                 description: "Zapatos rojos para correr",
                 currency: "USD",
                 price_min: "10.00",
                 price_max: "10.00"
               ),
               enqueue_chunk_index?: false
             )

    tool_plan = [
      %{tool: "search_catalog", arguments: %{"query" => "zapatos rojos", "limit" => 5}},
      %{
        tool: "get_product_context",
        arguments: %{"external_id" => "prod_org_blocked_shoes"}
      }
    ]

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn connection,
                                                                              products,
                                                                              _opts ->
      assert connection.token == "org-live-facts-token-123456"
      assert [%{external_id: "prod_org_allowed_shoes"}] = products
      {:ok, []}
    end)

    assert {:ok, result} =
             ToolPlanExecutor.execute(runtime_scope, nil, tool_plan, use_embeddings: false)

    assert result.failed_tool_count == 1
    assert result.tool_result_count == 1

    assert Enum.map(result.grounding_context.citations, & &1.external_id) == [
             "prod_org_allowed_shoes"
           ]

    refute inspect(result.tool_results) =~ "prod_org_blocked_shoes"
  end

  test "search_catalog treats vague budget language as ranking instead of numeric filtering" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    for {external_id, name, price} <- [
          {"prod_gift_budget", "Regalo economico", "8.00"},
          {"prod_gift_premium", "Regalo premium", "38.00"}
        ] do
      assert {:ok, {:inserted, _product}} =
               Catalog.upsert_product(
                 scope,
                 setting,
                 ecommerce_product(
                   external_id: external_id,
                   name: name,
                   description: "Regalo util para sorprender",
                   currency: "USD",
                   price_min: price,
                   price_max: price
                 ),
                 enqueue_chunk_index?: false
               )
    end

    tool_plan = [
      %{
        tool: "search_catalog",
        arguments: %{
          "query" => "regalo util economico",
          "limit" => 5,
          "price_filter" => %{
            "operator" => "lte",
            "amount" => "20000",
            "currency" => "VES",
            "currency_source" => "implicit"
          },
          "ranking_strategy" => "cheapest",
          "required_evidence" => ["product_match", "price"]
        }
      }
    ]

    assert {:ok, result} = ToolPlanExecutor.execute(scope, nil, tool_plan, use_embeddings: false)

    assert Enum.map(result.grounding_context.citations, & &1.external_id) == [
             "prod_gift_budget",
             "prod_gift_premium"
           ]

    assert result.grounding_context.metadata["price_filter"] == %{
             "operator" => "none",
             "currency_source" => "none"
           }

    assert result.grounding_context.metadata["retrieved_candidate_count"] == 2
    assert result.grounding_context.metadata["usable_match_count"] == 2
    assert result.grounding_context.metadata["filtered_out_count"] == 0
  end

  test "search_catalog returns clarification-required evidence for ambiguous currency filters" do
    scope = scope_fixture()

    tool_plan = [
      %{
        tool: "search_catalog",
        arguments: %{
          "query" => "regalo",
          "price_filter" => %{
            "operator" => "lt",
            "amount" => "15",
            "currency_source" => "ambiguous"
          }
        }
      }
    ]

    assert {:ok, result} = ToolPlanExecutor.execute(scope, nil, tool_plan, use_embeddings: false)

    assert result.failed_tool_count == 0
    assert result.tool_names == ["search_catalog"]
    assert result.grounding_context.metadata["evidence_status"] == "insufficient"

    assert result.grounding_context.metadata["limitations"] == [
             "Falta moneda explicita para comparar precios."
           ]
  end
end
