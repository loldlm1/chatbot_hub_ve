defmodule ChatbotHubVe.RAG.RetrieverTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.RAG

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
