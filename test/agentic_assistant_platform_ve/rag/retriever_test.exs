defmodule AgenticAssistantPlatformVe.RAG.RetrieverTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.Tenants

  test "retrieve_products/3 returns tenant-scoped active product citations" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    other_setting = connection_setting_fixture(other_scope)

    red =
      ecommerce_product(
        external_id: "prod_red",
        name: "Zapatos rojos deportivos",
        description: "Zapatos comodos para correr"
      )

    black = ecommerce_product(external_id: "prod_black", name: "Camisa negra")
    other = ecommerce_product(external_id: "prod_other", name: "Zapatos rojos externos")

    assert {:ok, {:inserted, red_document}} = Catalog.upsert_product(scope, setting, red)
    assert {:ok, {:inserted, _black_document}} = Catalog.upsert_product(scope, setting, black)

    assert {:ok, {:inserted, _other_document}} =
             Catalog.upsert_product(other_scope, other_setting, other)

    assert {:ok, context} = RAG.retrieve_products(scope, "zapatos rojos", use_embeddings: false)

    assert context.retrieval_mode == "lexical"
    assert [%{product: %{id: id, external_id: "prod_red"}}] = context.results
    assert id == red_document.id
    assert [%{key: "P1", title: "Zapatos rojos deportivos"}] = context.citations
    assert hd(context.citations).url == red.url
    assert context.prompt_text =~ "<retrieved_products_context>"
    assert context.prompt_text =~ "<citation_key>P1</citation_key>"
    assert context.prompt_text =~ "<title>Zapatos rojos deportivos</title>"
    assert context.prompt_text =~ "<external_id>prod_red</external_id>"
    assert context.prompt_text =~ "<retrieved_products_usage_policy>"

    assert {:ok, other_context} =
             RAG.retrieve_products(other_scope, "camisa negra", use_embeddings: false)

    assert other_context.results == []
  end

  test "retrieve_products/3 uses ready vectors and falls back to lexical when needed" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product(external_id: "prod_tenis", name: "Tenis deportivos livianos")

    assert {:ok, {:inserted, document}} = Catalog.upsert_product(scope, setting, product)
    assert {:ok, _embedded} = RAG.refresh_product_embedding(scope, document)

    assert {:ok, context} = RAG.retrieve_products(scope, "tenis deportivos")

    assert context.retrieval_mode in ["vector", "hybrid"]
    assert Enum.any?(context.results, &(&1.product.external_id == "prod_tenis"))
  end

  test "retrieve_products/3 prefers indexed chunks when product chunks are available" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    red =
      ecommerce_product(
        external_id: "prod_red_chunked",
        name: "Zapatos rojos deportivos",
        description: "Amortiguacion especial para correr largas distancias"
      )

    black =
      ecommerce_product(
        external_id: "prod_black_chunked",
        name: "Camisa negra",
        description: "Camisa casual de algodon"
      )

    assert {:ok, {:inserted, red_document}} =
             Catalog.upsert_product(scope, setting, red, enqueue_chunk_index?: false)

    assert {:ok, {:inserted, black_document}} =
             Catalog.upsert_product(scope, setting, black, enqueue_chunk_index?: false)

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, red_document)
    assert {:ok, _result} = RAG.refresh_product_chunks(scope, black_document)

    assert {:ok, context} =
             RAG.retrieve_products(scope, "amortiguacion para correr", use_embeddings: false)

    assert context.metadata["source"] == "rag_chunks"
    assert context.retrieval_mode == "lexical"
    assert [%{product: %{external_id: "prod_red_chunked"}, chunk: chunk}] = context.results
    assert chunk.chunk_kind == "description"
    assert context.prompt_text =~ "<chunk>"
    assert context.prompt_text =~ "Amortiguacion especial"
  end

  test "retrieve_products/3 searches only organization knowledge-scope tenants" do
    tenant = tenant_fixture()
    member_tenant = tenant_fixture()
    outside_tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    member_scope = Tenants.scope_for_tenant(member_tenant)
    outside_scope = Tenants.scope_for_tenant(outside_tenant)
    organization = organization_fixture()

    organization_tenant_fixture(organization, tenant)
    organization_tenant_fixture(organization, member_tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, scope.tenant_id)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, member_scope.tenant_id)
    assert {:ok, runtime_scope} = RuntimeScope.from_organization(organization)

    setting = connection_setting_fixture(scope, source_store_id: "store-main")
    member_setting = connection_setting_fixture(member_scope, source_store_id: "store-member")
    outside_setting = connection_setting_fixture(outside_scope, source_store_id: "store-outside")

    assert {:ok, {:inserted, _document}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(external_id: "prod_main", name: "Zapatos rojos principal")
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
             RAG.retrieve_products(runtime_scope, "zapatos rojos", use_chunks: false)

    external_ids = Enum.map(context.results, & &1.product.external_id)
    assert "prod_main" in external_ids
    assert "prod_member" in external_ids
    refute "prod_outside" in external_ids

    assert context.query.allowed_tenant_ids ==
             Enum.sort([scope.tenant_id, member_scope.tenant_id])

    assert context.prompt_text =~ scope.tenant_public_id
    assert context.prompt_text =~ member_scope.tenant_public_id
    assert context.prompt_text =~ "store-main"
    assert context.prompt_text =~ "store-member"
    refute context.prompt_text =~ "store-outside"
  end

  test "retrieve_products/3 searches scoped organization chunks without leaking outside tenants" do
    tenant = tenant_fixture()
    outside_tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    outside_scope = Tenants.scope_for_tenant(outside_tenant)
    organization = organization_fixture()

    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, scope.tenant_id)
    assert {:ok, runtime_scope} = RuntimeScope.from_organization(organization)

    setting = connection_setting_fixture(scope)
    outside_setting = connection_setting_fixture(outside_scope)

    assert {:ok, {:inserted, scoped_document}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_scoped_chunk",
                 name: "Tenis deportivos",
                 description: "Amortiguacion ultra suave para correr"
               ),
               enqueue_chunk_index?: false
             )

    assert {:ok, {:inserted, outside_document}} =
             Catalog.upsert_product(
               outside_scope,
               outside_setting,
               ecommerce_product(
                 external_id: "prod_outside_chunk",
                 name: "Tenis deportivos externos",
                 description: "Amortiguacion ultra suave para correr"
               ),
               enqueue_chunk_index?: false
             )

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, scoped_document)
    assert {:ok, _result} = RAG.refresh_product_chunks(outside_scope, outside_document)

    assert {:ok, context} =
             RAG.retrieve_products(runtime_scope, "amortiguacion correr", use_embeddings: false)

    assert context.metadata["source"] == "rag_chunks"
    assert Enum.map(context.results, & &1.product.external_id) == ["prod_scoped_chunk"]
  end

  test "retrieve_products/3 uses the configured store scheme for same-endpoint product cards" do
    scope = scope_fixture()

    setting =
      connection_setting_fixture(scope,
        base_url: "http://82.39.186.26:34159"
      )

    product =
      ecommerce_product(
        external_id: "prod_level",
        name: "Nivel de aluminio",
        url: "https://82.39.186.26:34159/products/nivel-de-aluminio",
        image_urls: ["https://82.39.186.26:34159/images/nivel.jpg"]
      )

    assert {:ok, {:inserted, _document}} = Catalog.upsert_product(scope, setting, product)

    assert {:ok, context} = RAG.retrieve_products(scope, "nivel aluminio", use_embeddings: false)

    assert [%{url: "http://82.39.186.26:34159/products/nivel-de-aluminio"}] =
             context.citations

    assert [%{image_url: "http://82.39.186.26:34159/images/nivel.jpg"}] = context.citations
  end

  test "retrieve_products/3 returns empty context for tiny queries" do
    scope = scope_fixture()

    assert {:ok, context} = RAG.retrieve_products(scope, "a")

    assert context.retrieval_mode == "none"
    assert context.results == []
    assert context.citations == []
  end
end
