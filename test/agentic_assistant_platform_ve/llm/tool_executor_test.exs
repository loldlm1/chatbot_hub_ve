defmodule AgenticAssistantPlatformVe.LLM.ToolExecutorTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  import AgenticAssistantPlatformVe.EcommerceFixtures
  import Mox

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.ToolExecutor

  setup :verify_on_exit!

  test "search_products returns tenant-scoped safe product context" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    product =
      ecommerce_product(
        external_id: "prod_red",
        name: "Zapatos rojos deportivos",
        description: "Zapatos livianos"
      )

    assert {:ok, {:inserted, _document}} = Catalog.upsert_product(scope, setting, product)

    assert {:ok, result} =
             ToolExecutor.execute(scope, "search_products", %{"query" => "zapatos rojos"})

    assert [%{"product" => product_result}] = result["results"]
    assert product_result["external_id"] == "prod_red"
    refute Map.has_key?(product_result, "tenant_id")
    refute inspect(result) =~ "#{scope.tenant_id}"
  end

  test "rejects unknown tools" do
    assert {:error, %Error{type: :invalid_request}} =
             ToolExecutor.execute(scope_fixture(), "checkout", %{})
  end

  test "get_live_facts resolves trusted runtime credentials and returns bounded public facts" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope, raw_credential: "test-live-facts-token-1234")

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn connection,
                                                                              products,
                                                                              _opts ->
      assert connection.token == "test-live-facts-token-1234"
      assert products == [%{external_id: "prod_red"}]

      {:ok,
       [
         %LiveFact{
           external_id: "prod_red",
           sku: "SKU-RED",
           in_stock: true,
           purchasable: true,
           available: true,
           currency: "VES",
           price: "1092.00",
           reference_currency: "USD",
           reference_price: "10.00",
           exchange_rate: "109.20",
           exchange_rate_updated_at: ~U[2026-05-15 00:00:00Z],
           price_updated_at: ~U[2026-05-15 00:00:00Z],
           updated_at: ~U[2026-05-15 00:00:00Z]
         }
       ]}
    end)

    assert {:ok, %{"facts" => [fact]}} =
             ToolExecutor.execute(
               scope,
               "get_live_facts",
               %{"products" => [%{"external_id" => "prod_red"}]},
               live_facts: %{setting: setting}
             )

    assert fact["external_id"] == "prod_red"
    assert fact["price"] == "1092.00"

    assert fact["price_reference"] == %{
             "reference_currency" => "USD",
             "reference_price" => "10.00",
             "exchange_rate" => "109.20",
             "exchange_rate_updated_at" => "2026-05-15T00:00:00Z",
             "price_updated_at" => "2026-05-15T00:00:00Z"
           }

    refute inspect(fact) =~ "test-live-facts-token-1234"
  end

  test "get_live_facts rejects a connection setting from another tenant" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    other_setting = connection_setting_fixture(other_scope)

    assert {:error, %Error{type: :invalid_request}} =
             ToolExecutor.execute(
               scope,
               "get_live_facts",
               %{"products" => [%{"external_id" => "prod_red"}]},
               live_facts: %{setting: other_setting}
             )
  end
end
