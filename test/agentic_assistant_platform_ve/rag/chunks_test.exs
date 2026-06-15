defmodule AgenticAssistantPlatformVe.RAG.ChunksTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Chunks

  test "refresh_product_chunks/3 upserts and embeds active product chunks idempotently" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product(name: "Zapatos rojos deportivos")

    assert {:ok, {:inserted, document}} =
             Catalog.upsert_product(scope, setting, product, enqueue_chunk_index?: false)

    assert {:ok, result} = RAG.refresh_product_chunks(scope, document)
    assert result.embedded == 3
    assert result.skipped == 0

    chunks = Chunks.list_chunks(scope, catalog_product_id: document.id)
    assert length(chunks) == 3
    assert Enum.all?(chunks, &(&1.chunk_status == "active"))
    assert Enum.all?(chunks, &(&1.embedding_status == "ready"))
    assert Enum.all?(chunks, &(&1.embedding_dimensions == 384))

    assert {:ok, second_result} = RAG.refresh_product_chunks(scope, document)
    assert second_result.embedded == 0
    assert second_result.skipped == 3

    other_scope = scope_fixture()
    refute Chunks.get_chunk(other_scope, hd(chunks).id)
  end

  test "refresh_product_chunks/3 marks chunks deleted for deleted products" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = ecommerce_product(external_id: "prod_deleted")

    assert {:ok, {:inserted, document}} =
             Catalog.upsert_product(scope, setting, product, enqueue_chunk_index?: false)

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, document)

    deleted_product = %{product | status: "deleted", checksum: "sha256:deleted"}

    assert {:ok, {:updated, deleted_document}} =
             Catalog.upsert_product(scope, setting, deleted_product, enqueue_chunk_index?: false)

    assert {:ok, result} = RAG.refresh_product_chunks(scope, deleted_document)
    assert result.deleted == 3

    assert Enum.all?(
             Chunks.list_chunks(scope, catalog_product_id: document.id),
             &(&1.chunk_status == "deleted" and &1.embedding_status == "skipped")
           )
  end
end
