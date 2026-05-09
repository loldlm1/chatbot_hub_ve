defmodule ChatbotHubVe.LLM.ToolExecutorTest do
  use ChatbotHubVe.DataCase, async: true

  import ChatbotHubVe.EcommerceFixtures

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.ToolExecutor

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
end
