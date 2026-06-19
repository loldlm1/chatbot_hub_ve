defmodule Mix.Tasks.Rag.SemanticGateTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG

  setup do
    original = Application.get_env(:agentic_assistant_platform_ve, :rag)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :rag, original)
    end)
  end

  test "passes in deterministic non-semantic mode and prints actionable counts" do
    original = Application.get_env(:agentic_assistant_platform_ve, :rag)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :rag,
      Keyword.merge(original,
        embedding_provider: :local,
        embedding_model: "local:hash-v1",
        embedding_dimensions: 384,
        bumblebee: [enabled: false]
      )
    )

    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    product = insert_product(scope, setting, "ready")

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, product)

    output =
      capture_io(fn ->
        Mix.Task.rerun("rag.semantic_gate", ["--tenant-public-id", scope.tenant_public_id])
      end)

    assert output =~ "semantic_expected=false"
    assert output =~ "serving_state=not_expected"
    assert output =~ "active_product_count=1"
    assert output =~ "active_products_with_chunks=1"
    assert output =~ "readiness_reason=semantic_embeddings_not_expected"
    assert output =~ "semantic_rag_ready=true"
    refute output =~ "Useful product description"
    refute output =~ "aapv_"
  end

  test "fails with a clear reason when bumblebee semantic chunks are missing" do
    original = Application.get_env(:agentic_assistant_platform_ve, :rag)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :rag,
      Keyword.merge(original,
        embedding_provider: :bumblebee,
        embedding_model: "sentence-transformers/all-MiniLM-L6-v2",
        embedding_dimensions: 384,
        bumblebee: [
          enabled: true,
          model_id: "sentence-transformers/all-MiniLM-L6-v2",
          serving_name: AgenticAssistantPlatformVe.RAG.Embeddings.Serving
        ]
      )
    )

    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    insert_product(scope, setting, "missing")

    assert_raise Mix.Error, ~r/semantic_rag_ready=false reason=serving_not_running/, fn ->
      capture_io(fn ->
        Mix.Task.rerun("rag.semantic_gate", ["--tenant-public-id", scope.tenant_public_id])
      end)
    end
  end

  test "rejects invalid options" do
    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      Mix.Task.rerun("rag.semantic_gate", ["--unknown"])
    end
  end

  defp insert_product(scope, setting, suffix) do
    assert {:ok, {:inserted, product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "phase56_semantic_#{suffix}",
                 name: "Phase 56 semantic #{suffix}"
               ),
               enqueue_chunk_index?: false
             )

    product
  end
end
