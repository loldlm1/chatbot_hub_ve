defmodule Mix.Tasks.Rag.ReindexChunksTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG.Chunks

  test "dry-run prints a bounded safe summary for a tenant public id" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    insert_product(scope, setting, "red")
    insert_product(scope, setting, "blue")

    output =
      capture_io(fn ->
        Mix.Task.rerun("rag.reindex_chunks", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--dry-run",
          "--limit",
          "1"
        ])
      end)

    assert output =~ "rag_reindex mode=dry_run"
    assert output =~ "tenant_public_id=#{scope.tenant_public_id}"
    assert output =~ "active_products=2"
    assert output =~ "selected_products=1"
    assert output =~ "limit=1"
    refute output =~ "Useful product description"
    refute output =~ "aapv_"
  end

  test "enqueue prints summary counts and queues bounded chunk jobs" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    insert_product(scope, setting, "red")
    insert_product(scope, setting, "blue")

    output =
      capture_io(fn ->
        Mix.Task.rerun("rag.reindex_chunks", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--limit",
          "2"
        ])
      end)

    assert output =~ "rag_reindex mode=enqueue"
    assert output =~ "selected_products=2"
    assert output =~ "queued=2"
    assert Repo.aggregate(Oban.Job, :count, :id) == 2
  end

  test "inline prints aggregate indexing counts without product text" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = insert_product(scope, setting, "inline")

    output =
      capture_io(fn ->
        Mix.Task.rerun("rag.reindex_chunks", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--inline",
          "--limit",
          "1"
        ])
      end)

    assert output =~ "rag_reindex mode=inline"
    assert output =~ "indexed=1"
    assert output =~ "chunks=3"
    assert output =~ "embedded=3"
    refute output =~ product.name
    assert length(Chunks.list_chunks(scope, catalog_product_id: product.id)) == 3
  end

  test "rejects unsafe limits and invalid options" do
    scope = scope_fixture()

    assert_raise Mix.Error, ~r/--limit must be greater than 0/, fn ->
      Mix.Task.rerun("rag.reindex_chunks", [
        "--tenant-public-id",
        scope.tenant_public_id,
        "--limit",
        "0"
      ])
    end

    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      Mix.Task.rerun("rag.reindex_chunks", ["--unknown"])
    end
  end

  defp insert_product(scope, setting, suffix) do
    assert {:ok, {:inserted, product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "phase56_#{suffix}",
                 name: "Phase 56 #{suffix} product"
               ),
               enqueue_chunk_index?: false
             )

    product
  end
end
