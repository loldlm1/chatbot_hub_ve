defmodule AgenticAssistantPlatformVe.RAG.Workers.ProductChunkIndexWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG.Chunks
  alias AgenticAssistantPlatformVe.RAG.Workers.ProductChunkIndexWorker

  test "perform/1 indexes chunks for a tenant product" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product(name: "Zapatos rojos deportivos")

    assert {:ok, {:inserted, document}} =
             Catalog.upsert_product(scope, setting, product, enqueue_chunk_index?: false)

    assert :ok =
             perform_job(ProductChunkIndexWorker, %{
               "tenant_id" => scope.tenant_id,
               "product_id" => document.id
             })

    chunks = Chunks.list_chunks(scope, catalog_product_id: document.id)
    assert length(chunks) == 3
    assert Enum.all?(chunks, &(&1.embedding_status == "ready"))
  end

  test "enqueue/3 inserts a unique embeddings job" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product()

    assert {:ok, {:inserted, document}} =
             Catalog.upsert_product(scope, setting, product, enqueue_chunk_index?: false)

    assert {:ok, job} = ProductChunkIndexWorker.enqueue(scope.tenant_id, document.id)
    assert job.queue == "embeddings"
    assert job.args["tenant_id"] == scope.tenant_id
    assert job.args["product_id"] == document.id
  end
end
