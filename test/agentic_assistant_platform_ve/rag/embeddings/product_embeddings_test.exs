defmodule AgenticAssistantPlatformVe.RAG.Embeddings.ProductEmbeddingsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.RAG

  test "refresh_product_embedding/3 stores a tenant-scoped local vector" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product(external_id: "prod_red", name: "Zapatos rojos deportivos")

    assert {:ok, {:inserted, %ProductDocument{} = document}} =
             Catalog.upsert_product(scope, setting, product)

    assert {:ok, %ProductDocument{} = embedded} = RAG.refresh_product_embedding(scope, document)

    assert embedded.embedding_status == "ready"
    assert embedded.embedding_model == "local:hash-v1"
    assert embedded.embedding_dimensions == 384
    assert embedded.embedding_text_hash
    assert embedded.embedded_at
    assert embedded.embedding
  end

  test "refresh_product_embedding/3 rejects cross-tenant products" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product(external_id: "prod_red")

    assert {:ok, {:inserted, document}} = Catalog.upsert_product(scope, setting, product)

    assert {:error, :not_found} = RAG.refresh_product_embedding(other_scope, document)
  end
end
