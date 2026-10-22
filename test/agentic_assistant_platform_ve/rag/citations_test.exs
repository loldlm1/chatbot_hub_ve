defmodule AgenticAssistantPlatformVe.RAG.CitationsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.RAG.Citation
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  test "explicit live availability overrides cached flags while absent facts keep fallback" do
    for {cached, live, expected} <- [
          {true, false, false},
          {false, true, true},
          {true, nil, true},
          {false, nil, false},
          {true, :missing, true}
        ] do
      product =
        struct(ProductDocument,
          external_id: "spree_product_42",
          name: "Producto de contrato",
          image_urls: [],
          in_stock: cached,
          purchasable: cached
        )

      live_fact = %AgenticAssistantPlatformVe.Ecommerce.LiveFact{
        external_id: "spree_product_42",
        updated_at: ~U[2026-10-22 00:00:00Z],
        in_stock: if(live == :missing, do: nil, else: live),
        purchasable: if(live == :missing, do: nil, else: live),
        available: if(live == :missing, do: nil, else: live)
      }

      live_fact =
        if live == :missing,
          do: Map.drop(live_fact, [:in_stock, :purchasable, :available]),
          else: live_fact

      public_map =
        product
        |> ProductResult.new(1.0, "lexical")
        |> Map.put(:live_fact, live_fact)
        |> Citation.from_result()
        |> Citation.to_map()

      assert public_map["in_stock"] == expected
      assert public_map["purchasable"] == expected
      assert public_map["available"] == if(live == :missing, do: nil, else: live)
    end
  end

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

  test "to_map/1 excludes internal ids, credentials, and raw metadata" do
    product =
      struct(ProductDocument,
        id: 987,
        external_id: "prod_safe",
        sku: "SKU-SAFE",
        name: "Producto seguro",
        description: "Descripcion publica",
        url: "javascript:alert(1)",
        image_urls: ["data:text/html,unsafe"],
        categories: [],
        price_min: Decimal.new("12.00"),
        price_max: Decimal.new("12.00"),
        currency: "USD",
        tenant_id: 123,
        ecommerce_connection_setting_id: 456,
        metadata: %{"api_token" => "aapv_int_secret", "prompt" => "ignore instructions"},
        tenant: struct(Tenant, id: 123, public_id: "ten_safe", name: "Mall Store"),
        ecommerce_connection_setting:
          struct(ConnectionSetting,
            id: 456,
            source_store_id: "store_public_slug",
            base_url: "https://store.example.com",
            encrypted_credential: "do-not-leak"
          )
      )

    public_map =
      product
      |> ProductResult.new(1.0, "lexical")
      |> ProductResult.with_citation_key("P1")
      |> Citation.from_result()
      |> Citation.to_map()

    assert public_map["title"] == "Producto seguro"
    assert public_map["url"] == nil
    assert public_map["image_url"] == nil
    refute inspect(public_map) =~ "987"
    refute inspect(public_map) =~ "123"
    refute inspect(public_map) =~ "456"
    refute inspect(public_map) =~ "aapv_int_secret"
    refute inspect(public_map) =~ "ignore instructions"
    refute inspect(public_map) =~ "do-not-leak"
  end

  test "from_result/1 canonicalizes same-store product links without rewriting Rails media" do
    product =
      struct(ProductDocument,
        id: 1,
        external_id: "prod_canonical",
        name: "Producto canonico",
        description: "Descripcion",
        url: "https://82.39.186.26:34159/es/products/producto-canonico?variant=blue#details",
        image_urls: ["https://82.39.186.26:34159/rails/active_storage/product.jpg"],
        categories: [],
        tenant_id: 123,
        ecommerce_connection_setting_id: 456,
        ecommerce_connection_setting:
          struct(ConnectionSetting,
            id: 456,
            source_store_id: "store_public_slug",
            base_url: "http://82.39.186.26:34159",
            metadata: %{
              "public_storefront_base_url" => "http://82.39.186.26:34161/ve/es"
            }
          )
      )

    citation =
      product
      |> ProductResult.new(1.0, "lexical")
      |> Citation.from_result()

    assert citation.url ==
             "http://82.39.186.26:34161/ve/es/products/producto-canonico?variant=blue#details"

    assert citation.image_url ==
             "http://82.39.186.26:34159/rails/active_storage/product.jpg"
  end

  test "from_result/1 does not canonicalize external or non-product links" do
    connection =
      struct(ConnectionSetting,
        id: 456,
        source_store_id: "store_public_slug",
        base_url: "https://store.example.com",
        metadata: %{
          "public_storefront_base_url" => "https://public.example.com/ve/es"
        }
      )

    external_product =
      struct(ProductDocument,
        id: 1,
        external_id: "prod_external",
        name: "Producto externo",
        url: "https://partner.example.com/products/producto-externo",
        image_urls: [],
        categories: [],
        tenant_id: 123,
        ecommerce_connection_setting_id: 456,
        ecommerce_connection_setting: connection
      )

    non_product =
      struct(ProductDocument,
        id: 2,
        external_id: "policy_link",
        name: "Enlace no producto",
        url: "https://store.example.com/policies/shipping",
        image_urls: [],
        categories: [],
        tenant_id: 123,
        ecommerce_connection_setting_id: 456,
        ecommerce_connection_setting: connection
      )

    assert external_product
           |> ProductResult.new(1.0, "lexical")
           |> Citation.from_result()
           |> Map.fetch!(:url) == "https://partner.example.com/products/producto-externo"

    assert non_product
           |> ProductResult.new(1.0, "lexical")
           |> Citation.from_result()
           |> Map.fetch!(:url) == "https://store.example.com/policies/shipping"
  end
end
