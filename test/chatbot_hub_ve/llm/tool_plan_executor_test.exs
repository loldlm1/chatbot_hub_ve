defmodule ChatbotHubVe.LLM.ToolPlanExecutorTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.LLM.ToolPlanExecutor

  test "executes planner-selected read-only tools server-side and returns merged candidates" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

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
      %{tool: "search_products", arguments: %{"query" => "martillo", "limit" => 1}},
      %{tool: "get_product_context", arguments: %{"external_id" => "prod_martillo_phase22"}},
      %{
        tool: "get_live_facts",
        arguments: %{"products" => [%{"external_id" => "prod_martillo_phase22"}]}
      }
    ]

    assert {:ok, result} =
             ToolPlanExecutor.execute(scope, nil, tool_plan, use_embeddings: false)

    assert result.tool_names == ["search_products", "get_product_context", "get_live_facts"]
    assert result.failed_tool_count == 1
    assert result.tool_result_count >= 1

    assert Enum.any?(
             result.grounding_context.citations,
             &(&1.external_id == "prod_martillo_phase22")
           )

    assert Enum.any?(result.tool_results, &(&1["tool"] == "get_live_facts"))
  end
end
