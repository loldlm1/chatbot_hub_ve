defmodule AgenticAssistantPlatformVe.RAG.LiveFactsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  import Mox

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.LiveFacts
  alias AgenticAssistantPlatformVe.Tenants

  setup :verify_on_exit!

  test "runtime enrichment keeps connection identities distinct for the same external ID" do
    scope = scope_fixture()

    a =
      connection_setting_fixture(scope,
        source_store_id: "first",
        raw_credential: "PRIVATE-FIRST-SYNTHETIC-TOKEN"
      )

    b =
      connection_setting_fixture(scope,
        source_store_id: "second",
        raw_credential: "PRIVATE-SECOND-SYNTHETIC-TOKEN"
      )

    for {setting, name} <- [{a, "Zapatos rojos A"}, {b, "Zapatos rojos B"}] do
      {:ok, {:inserted, _}} =
        Catalog.upsert_product(scope, setting, ecommerce_product(external_id: "same", name: name),
          enqueue_chunk_index?: false
        )
    end

    {:ok, context} =
      RAG.retrieve_products(scope, "zapatos rojos", use_chunks: true, use_embeddings: false)

    assert length(context.results) == 2

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, 2, fn connection,
                                                                                 products,
                                                                                 _ ->
      assert [%{external_id: "same"}] = products

      case connection.metadata.connection_setting_id do
        id when id == a.id ->
          assert connection.token == "PRIVATE-FIRST-SYNTHETIC-TOKEN"

          {:ok,
           [
             %LiveFact{
               external_id: "same",
               updated_at: ~U[2026-10-23 00:00:00Z],
               price: "0.00",
               currency: "USD",
               in_stock: false,
               available: false,
               purchasable: false
             }
           ]}

        id when id == b.id ->
          assert connection.token == "PRIVATE-SECOND-SYNTHETIC-TOKEN"

          {:ok,
           [
             %LiveFact{
               external_id: "same",
               updated_at: ~U[2026-10-23 00:00:00Z],
               price: nil,
               currency: "USD",
               in_stock: true
             }
           ]}
      end
    end)

    assert {:ok, enriched} = LiveFacts.enrich_retrieved(scope, context)
    assert enriched.live_facts_status == "succeeded"
    by_store = Map.new(enriched.citations, &{&1.source_store_id, &1})
    assert by_store["first"].price == "0.00"
    assert by_store["first"].in_stock == false
    assert by_store["second"].price == nil
    assert by_store["second"].in_stock == true
  end

  test "runtime enrichment rejects foreign input before credential lookup or HTTP" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    {:ok, {:inserted, _}} =
      Catalog.upsert_product(scope, setting, ecommerce_product(name: "Zapatos rojos"),
        enqueue_chunk_index?: false
      )

    {:ok, context} = RAG.retrieve_products(scope, "zapatos rojos", use_embeddings: false)

    assert {:error, :evidence_scope_unavailable} =
             LiveFacts.enrich_retrieved(scope_fixture(), context)
  end

  test "runtime enrichment denies HTTP source endpoints before sending sensitive data" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope, base_url: "http://insecure.example.com")

    {:ok, {:inserted, _}} =
      Catalog.upsert_product(scope, setting, ecommerce_product(name: "Zapatos rojos"),
        enqueue_chunk_index?: false
      )

    {:ok, context} = RAG.retrieve_products(scope, "zapatos rojos", use_embeddings: false)
    assert {:ok, enriched} = LiveFacts.enrich_retrieved(scope, context)
    assert enriched.live_facts_status == "failed"
    assert hd(enriched.citations).facts_source == "catalog"
  end

  test "enrich/5 merges live facts into citations with an explicit runtime token" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    token = "aapv_int_runtime_secret"
    product = ecommerce_product(external_id: "prod_red", name: "Zapatos rojos")

    assert {:ok, {:inserted, _document}} = Catalog.upsert_product(scope, setting, product)
    assert {:ok, context} = RAG.retrieve_products(scope, "zapatos rojos", use_embeddings: false)

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn connection,
                                                                              products,
                                                                              _opts ->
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

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn connection,
                                                                              products,
                                                                              _opts ->
      assert connection.token == token
      assert [%{external_id: "prod_blue"}] = products
      {:ok, []}
    end)

    assert {:ok, enriched} = LiveFacts.enrich(scope, context, setting, [])
    assert enriched.live_facts_status == "partial"
  end

  test "enrich/3 groups organization live facts by tenant connection and degrades partial failures" do
    tenant = tenant_fixture(name: "Principal")
    member_tenant = tenant_fixture(name: "Sucursal")
    outside_tenant = tenant_fixture(name: "Outside")
    scope = Tenants.scope_for_tenant(tenant)
    member_scope = Tenants.scope_for_tenant(member_tenant)
    outside_scope = Tenants.scope_for_tenant(outside_tenant)
    organization = organization_fixture()

    organization_tenant_fixture(organization, tenant)
    organization_tenant_fixture(organization, member_tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant.id)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, member_tenant.id)
    assert {:ok, runtime_scope} = RuntimeScope.from_organization(organization)

    setting =
      connection_setting_fixture(scope,
        raw_credential: "test-live-facts-principal-token",
        source_store_id: "principal"
      )

    member_setting =
      connection_setting_fixture(member_scope,
        raw_credential: "test-live-facts-member-token",
        source_store_id: "member"
      )

    outside_setting =
      connection_setting_fixture(outside_scope,
        raw_credential: "test-live-facts-outside-token",
        source_store_id: "outside"
      )

    assert {:ok, {:inserted, _document}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(external_id: "prod_principal", name: "Zapatos rojos")
             )

    assert {:ok, {:inserted, _document}} =
             Catalog.upsert_product(
               member_scope,
               member_setting,
               ecommerce_product(external_id: "prod_member", name: "Zapatos rojos sucursal")
             )

    assert {:ok, {:inserted, _document}} =
             Catalog.upsert_product(
               outside_scope,
               outside_setting,
               ecommerce_product(external_id: "prod_outside", name: "Zapatos rojos externo")
             )

    assert {:ok, context} =
             RAG.retrieve_products(runtime_scope, "zapatos rojos",
               use_chunks: false,
               use_embeddings: false
             )

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, 2, fn connection,
                                                                                 products,
                                                                                 _opts ->
      case connection.token do
        "test-live-facts-principal-token" ->
          assert [%{external_id: "prod_principal"}] = products

          {:ok,
           [
             %LiveFact{
               external_id: "prod_principal",
               sku: "SKU-prod_principal",
               in_stock: true,
               purchasable: true,
               available: true,
               currency: "VES",
               price: "100.00",
               updated_at: ~U[2026-05-08 00:00:00Z]
             }
           ]}

        "test-live-facts-member-token" ->
          assert [%{external_id: "prod_member"}] = products
          {:error, :timeout}
      end
    end)

    assert {:ok, enriched} = LiveFacts.enrich(runtime_scope, context, live_facts_limit: 5)

    assert enriched.live_facts_status == "partial"
    facts_by_product = Map.new(enriched.results, &{&1.product.external_id, &1.live_fact})
    assert facts_by_product["prod_principal"].price == "100.00"
    assert facts_by_product["prod_member"] == nil
    refute Map.has_key?(facts_by_product, "prod_outside")
    assert enriched.prompt_text =~ "<source_store_id>principal</source_store_id>"
    assert enriched.prompt_text =~ "<store_name>Principal</store_name>"
    refute enriched.prompt_text =~ "test-live-facts"
  end
end
