defmodule AgenticAssistantPlatformVe.RAG.Embeddings.HealthTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health

  test "runtime_summary/0 reports bumblebee semantic expectation safely" do
    original = Application.get_env(:agentic_assistant_platform_ve, :rag)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :rag, original)
    end)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :rag,
      Keyword.merge(original,
        embedding_provider: :bumblebee,
        embedding_dimensions: 384,
        bumblebee: [
          enabled: true,
          model_id: "sentence-transformers/all-MiniLM-L6-v2",
          serving_name: AgenticAssistantPlatformVe.RAG.Embeddings.Serving
        ]
      )
    )

    summary = Health.runtime_summary()

    assert summary.provider == :bumblebee
    assert summary.semantic_expected == true
    assert summary.model == "sentence-transformers/all-MiniLM-L6-v2"
    assert summary.serving_running == false
    assert summary.serving_state == "not_running"
  end

  test "tenant_index_summary/1 reports stale active products without chunk coverage" do
    original = Application.get_env(:agentic_assistant_platform_ve, :rag)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :rag, original)
    end)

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

    assert {:ok, {:inserted, product}} =
             Catalog.upsert_product(scope, setting, ecommerce_product(),
               enqueue_chunk_index?: false
             )

    stale_summary = Health.tenant_index_summary(scope)

    assert stale_summary.active_product_count == 1
    assert stale_summary.active_products_with_chunks == 0
    assert stale_summary.active_products_missing_chunks == 1
    assert stale_summary.readiness_reason == "semantic_embeddings_not_expected"
    assert stale_summary.semantic_ready == true

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, product)

    ready_summary = Health.tenant_index_summary(scope)

    assert ready_summary.active_product_count == 1
    assert ready_summary.active_products_with_chunks == 1
    assert ready_summary.active_products_missing_chunks == 0
    assert ready_summary.active_pending_chunks == 0
    assert ready_summary.semantic_ready == true
  end
end
