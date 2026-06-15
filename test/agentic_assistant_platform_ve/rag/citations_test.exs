defmodule AgenticAssistantPlatformVe.RAG.CitationsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.RAG.Citation
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  test "from_result/1 includes safe store-aware source metadata" do
    product =
      struct(ProductDocument,
        id: 1,
        external_id: "prod_red",
        sku: "SKU-RED",
        name: "Zapatos rojos",
        description: "Zapatos comodos",
        url: "https://store.example.com/products/prod_red",
        image_urls: [],
        categories: [],
        price_min: Decimal.new("12.00"),
        price_max: Decimal.new("12.00"),
        currency: "USD",
        tenant_id: 123,
        ecommerce_connection_setting_id: 456,
        tenant: struct(Tenant, id: 123, public_id: "ten_safe", name: "Mall Store"),
        ecommerce_connection_setting:
          struct(ConnectionSetting,
            id: 456,
            source_store_id: "store_public_slug",
            base_url: "https://store.example.com",
            encrypted_credential: "do-not-leak"
          )
      )

    citation =
      product
      |> ProductResult.new(1.0, "lexical")
      |> ProductResult.with_citation_key("P1")
      |> Citation.from_result()

    assert citation.store_name == "Mall Store"
    assert citation.source_store_id == "store_public_slug"
    assert citation.source_label == "Mall Store / store_public_slug"

    public_map = Citation.to_map(citation)
    assert public_map["store_name"] == "Mall Store"
    assert public_map["source_store_id"] == "store_public_slug"
    assert public_map["source_label"] == "Mall Store / store_public_slug"
    refute inspect(public_map) =~ "123"
    refute inspect(public_map) =~ "456"
    refute inspect(public_map) =~ "do-not-leak"
  end
end
