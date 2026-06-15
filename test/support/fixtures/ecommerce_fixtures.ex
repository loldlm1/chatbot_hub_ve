defmodule AgenticAssistantPlatformVe.EcommerceFixtures do
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.Product
  alias AgenticAssistantPlatformVe.Ecommerce.ProductPage

  def unique_connection_name do
    "Store #{System.unique_integer([:positive])}"
  end

  def valid_connection_setting_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      name: unique_connection_name(),
      provider: "custom",
      base_url: "https://store.example.com",
      status: "active",
      auth_strategy: "bearer",
      credential_hint: "aapv_int_1234",
      raw_credential: "test-ecommerce-access-token-#{System.unique_integer([:positive])}",
      settings: %{},
      metadata: %{}
    })
  end

  def connection_setting_fixture(scope, attrs \\ %{}) do
    {:ok, setting} =
      Ecommerce.create_connection_setting(scope, valid_connection_setting_attrs(attrs))

    setting
  end

  def ecommerce_product(attrs \\ %{}) do
    attrs = Map.new(attrs)
    external_id = Map.get(attrs, :external_id, "prod_#{System.unique_integer([:positive])}")
    name = Map.get(attrs, :name, "Demo Product #{external_id}")

    struct!(
      Product,
      Map.merge(
        %{
          contract_version: "2026-05-07",
          external_id: external_id,
          variant_ids: ["#{external_id}_default"],
          locale: "es-VE",
          slug: external_id,
          name: name,
          description: "Useful product description",
          sku: "SKU-#{external_id}",
          categories: ["Category"],
          tags: ["tag"],
          options: [%{"name" => "Size", "values" => ["M"]}],
          status: "active",
          purchasable: true,
          in_stock: true,
          currency: "USD",
          price_min: "12.00",
          price_max: "12.00",
          popularity_score: "0.0",
          updated_at: ~U[2026-05-07 00:00:00Z],
          checksum: "sha256:#{external_id}",
          url: "https://store.example.com/products/#{external_id}",
          image_urls: ["https://store.example.com/images/#{external_id}.jpg"],
          metadata: %{}
        },
        attrs
      )
    )
  end

  def product_page(products, attrs \\ %{}) do
    attrs = Map.new(attrs)

    struct!(
      ProductPage,
      Map.merge(
        %{
          contract_version: "2026-05-07",
          products: products,
          next_cursor: nil,
          previous_cursor: nil,
          has_more: false,
          page_size: length(products),
          total_count: length(products)
        },
        attrs
      )
    )
  end
end
