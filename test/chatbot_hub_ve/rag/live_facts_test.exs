defmodule ChatbotHubVe.RAG.LiveFactsTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Ecommerce.LiveFact
  alias ChatbotHubVe.RAG
  alias ChatbotHubVe.RAG.LiveFacts

  setup :verify_on_exit!

  test "enrich/5 merges live facts into citations with an explicit runtime token" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    token = "chv_int_runtime_secret"
    product = ecommerce_product(external_id: "prod_red", name: "Zapatos rojos")

    assert {:ok, {:inserted, _document}} = Catalog.upsert_product(scope, setting, product)
    assert {:ok, context} = RAG.retrieve_products(scope, "zapatos rojos", use_embeddings: false)

    expect(ChatbotHubVe.Ecommerce.MockProvider, :live_facts, fn connection, products, _opts ->
      assert connection.token == token
      assert [%{external_id: "prod_red"}] = products

      {:ok,
       [
         %LiveFact{
           external_id: "prod_red",
           sku: product.sku,
           in_stock: true,
           purchasable: true,
           available: true,
           currency: "VES",
           price: "1638.00",
           reference_currency: "USD",
           reference_price: "15.00",
           exchange_rate: "109.20",
           exchange_rate_updated_at: ~U[2026-05-08 00:00:00Z],
           updated_at: ~U[2026-05-08 00:00:00Z]
         }
       ]}
    end)

    assert {:ok, enriched} = LiveFacts.enrich(scope, context, setting, token)

    assert enriched.live_facts_status == "succeeded"

    assert [
             %{
               facts_source: "live_facts",
               price: "1638.00",
               reference_currency: "USD",
               reference_price: "15.00",
               exchange_rate: "109.20"
             }
           ] = enriched.citations

    assert enriched.prompt_text =~ "<reference_price>USD 15.00</reference_price>"
    assert enriched.prompt_text =~ "<exchange_rate>VES 109.20 por USD 1</exchange_rate>"
    assert enriched.prompt_text =~ "<live_facts_status>succeeded</live_facts_status>"
    assert enriched.prompt_text =~ "<retrieved_products_usage_policy>"
  end

  test "enrich/5 skips live facts without a runtime token" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product(external_id: "prod_red", name: "Zapatos rojos")

    assert {:ok, {:inserted, _document}} = Catalog.upsert_product(scope, setting, product)
    assert {:ok, context} = RAG.retrieve_products(scope, "zapatos rojos", use_embeddings: false)

    assert {:ok, skipped} = LiveFacts.enrich(scope, context, setting, nil)

    assert skipped.live_facts_status == "skipped"
  end

  test "enrich/4 resolves encrypted connection credential server-side" do
    scope = scope_fixture()
    token = "test-live-facts-encrypted-token"
    setting = connection_setting_fixture(scope, raw_credential: token)
    product = ecommerce_product(external_id: "prod_blue", name: "Camisa azul")

    assert {:ok, {:inserted, _document}} = Catalog.upsert_product(scope, setting, product)
    assert {:ok, context} = RAG.retrieve_products(scope, "camisa azul", use_embeddings: false)

    expect(ChatbotHubVe.Ecommerce.MockProvider, :live_facts, fn connection, products, _opts ->
      assert connection.token == token
      assert [%{external_id: "prod_blue"}] = products
      {:ok, []}
    end)

    assert {:ok, enriched} = LiveFacts.enrich(scope, context, setting, [])
    assert enriched.live_facts_status == "partial"
  end
end
