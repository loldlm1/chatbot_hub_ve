defmodule AgenticAssistantPlatformVe.RAG.Workers.ProductEmbeddingWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG.Workers.ProductEmbeddingWorker

  test "worker refreshes product embeddings through the local provider" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product(external_id: "prod_red", name: "Zapatos rojos")

    assert {:ok, {:inserted, document}} = Catalog.upsert_product(scope, setting, product)

    assert :ok =
             perform_job(ProductEmbeddingWorker, %{
               tenant_id: scope.tenant_id,
               product_id: document.id
             })

    embedded = Catalog.get_product(scope, document.id)
    assert embedded.embedding_status == "ready"
    assert embedded.embedding_model == "local:hash-v1"
  end
end
