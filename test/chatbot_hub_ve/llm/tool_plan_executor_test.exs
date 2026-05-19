defmodule ChatbotHubVe.LLM.ToolPlanExecutorTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Ecommerce.LiveFact
  alias ChatbotHubVe.LLM.ToolPlanExecutor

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

    expect(ChatbotHubVe.Ecommerce.MockProvider, :live_facts, fn connection, products, _opts ->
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
end
