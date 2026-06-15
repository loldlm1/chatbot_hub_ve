defmodule AgenticAssistantPlatformVe.RAG.Chunkers.CatalogProductTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG.Chunkers.CatalogProduct

  test "build/1 creates safe product chunks with stable hashes" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    product =
      ecommerce_product(
        name: "Zapatos rojos deportivos",
        description: "Zapatos comodos para correr",
        metadata: %{"brand" => "Demo", "api_token" => "aapv_int_secret"}
      )

    assert {:ok, {:inserted, document}} =
             Catalog.upsert_product(scope, setting, product, enqueue_chunk_index?: false)

    chunks = CatalogProduct.build(document)

    assert Enum.map(chunks, & &1.chunk_kind) == ["identity", "description", "commerce"]
    assert Enum.all?(chunks, &(&1.source_type == "catalog_product"))
    assert Enum.all?(chunks, &(&1.source_id == Integer.to_string(document.id)))
    assert Enum.all?(chunks, &(byte_size(&1.content_hash) == 32))
    assert Enum.any?(chunks, &String.contains?(&1.content, "Zapatos rojos deportivos"))
    refute inspect(chunks) =~ "aapv_int_secret"
  end
end
