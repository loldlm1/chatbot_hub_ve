defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Health do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def runtime_summary do
    rag_config = Application.get_env(:agentic_assistant_platform_ve, :rag, [])
    bumblebee_config = Keyword.get(rag_config, :bumblebee, [])

    serving_name =
      Keyword.get(
        bumblebee_config,
        :serving_name,
        AgenticAssistantPlatformVe.RAG.Embeddings.Serving
      )

    %{
      provider: rag_config[:embedding_provider],
      model: embedding_model(rag_config, bumblebee_config),
      dimensions: rag_config[:embedding_dimensions] || 384,
      bumblebee_enabled: Keyword.get(bumblebee_config, :enabled, false),
      serving_name: inspect(serving_name),
      serving_running: serving_running?(serving_name),
      serving_state: serving_state(serving_name, rag_config, bumblebee_config),
      semantic_expected: semantic_expected?(rag_config, bumblebee_config)
    }
  end

  def tenant_index_summary(%Scope{} = scope) do
    active_product_count = active_product_count(scope)
    active_products_with_chunks = active_products_with_chunks(scope)
    active_products_missing_chunks = max(active_product_count - active_products_with_chunks, 0)

    %{
      chunks_by_embedding_status: count_by(scope, :embedding_status),
      chunks_by_model: count_by(scope, :embedding_model),
      chunks_by_dimension: count_by(scope, :embedding_dimensions),
      active_product_count: active_product_count,
      active_products_with_chunks: active_products_with_chunks,
      active_products_missing_chunks: active_products_missing_chunks,
      active_local_hash_chunks: active_local_hash_chunks(scope),
      active_failed_chunks: active_status_count(scope, "failed"),
      active_pending_chunks: active_status_count(scope, "pending"),
      semantic_ready: semantic_ready?(scope),
      readiness_reason: readiness_reason(scope)
    }
  end

  def readiness_reason(%Scope{} = scope) do
    runtime = runtime_summary()

    %{
      active_products_missing_chunks: missing_chunks,
      active_local_hash_chunks: local_hash_chunks,
      active_failed_chunks: failed_chunks,
      active_pending_chunks: pending_chunks
    } = index_counts(scope)

    cond do
      not runtime.semantic_expected ->
        "semantic_embeddings_not_expected"

      not runtime.serving_running ->
        "serving_not_running"

      missing_chunks > 0 ->
        "active_products_missing_chunks"

      local_hash_chunks > 0 ->
        "active_local_hash_chunks"

      failed_chunks > 0 ->
        "active_failed_chunks"

      pending_chunks > 0 ->
        "active_pending_chunks"

      true ->
        "ready"
    end
  end

  def semantic_ready?(%Scope{} = scope) do
    summary = runtime_summary()
    index = index_counts(scope)

    cond do
      not summary.semantic_expected ->
        true

      not summary.serving_running ->
        false

      index.active_products_missing_chunks > 0 ->
        false

      index.active_local_hash_chunks > 0 ->
        false

      index.active_failed_chunks > 0 ->
        false

      index.active_pending_chunks > 0 ->
        false

      true ->
        true
    end
  end

  defp embedding_model(rag_config, bumblebee_config) do
    if rag_config[:embedding_provider] == :bumblebee do
      Keyword.get(bumblebee_config, :model_id, rag_config[:embedding_model])
    else
      rag_config[:embedding_model]
    end
  end

  defp semantic_expected?(rag_config, bumblebee_config) do
    rag_config[:embedding_provider] == :bumblebee and
      Keyword.get(bumblebee_config, :enabled, false)
  end

  defp serving_state(serving_name, rag_config, bumblebee_config) do
    cond do
      not semantic_expected?(rag_config, bumblebee_config) -> "not_expected"
      serving_running?(serving_name) -> "running"
      true -> "not_running"
    end
  end

  defp serving_running?(name) when is_atom(name), do: not is_nil(Process.whereis(name))
  defp serving_running?({:local, name}) when is_atom(name), do: not is_nil(Process.whereis(name))
  defp serving_running?(_name), do: false

  defp count_by(%Scope{} = scope, field) do
    Chunk
    |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
    |> group_by([chunk], field(chunk, ^field))
    |> select([chunk], {field(chunk, ^field), count(chunk.id)})
    |> Repo.all()
    |> Map.new(fn {key, count} -> {to_string(key || "unknown"), count} end)
  end

  defp active_local_hash_chunks(%Scope{} = scope) do
    Chunk
    |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
    |> where([chunk], chunk.chunk_status == "active")
    |> where([chunk], chunk.embedding_model == "local:hash-v1")
    |> Repo.aggregate(:count, :id)
  end

  defp active_status_count(%Scope{} = scope, status) do
    Chunk
    |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
    |> where([chunk], chunk.chunk_status == "active")
    |> where([chunk], chunk.embedding_status == ^status)
    |> Repo.aggregate(:count, :id)
  end

  defp active_product_count(%Scope{} = scope) do
    ProductDocument
    |> where([product], product.tenant_id == ^scope.tenant_id)
    |> where([product], product.catalog_status == "active")
    |> Repo.aggregate(:count, :id)
  end

  defp active_products_with_chunks(%Scope{} = scope) do
    Chunk
    |> join(:inner, [chunk], product in ProductDocument,
      on: product.id == chunk.catalog_product_id
    )
    |> where([chunk, product], chunk.tenant_id == ^scope.tenant_id)
    |> where([chunk, product], product.tenant_id == ^scope.tenant_id)
    |> where([chunk, product], chunk.chunk_status == "active")
    |> where([chunk, product], product.catalog_status == "active")
    |> select([chunk, _product], count(chunk.catalog_product_id, :distinct))
    |> Repo.one()
  end

  defp index_counts(%Scope{} = scope) do
    active_product_count = active_product_count(scope)
    active_products_with_chunks = active_products_with_chunks(scope)

    %{
      active_products_missing_chunks: max(active_product_count - active_products_with_chunks, 0),
      active_local_hash_chunks: active_local_hash_chunks(scope),
      active_failed_chunks: active_status_count(scope, "failed"),
      active_pending_chunks: active_status_count(scope, "pending")
    }
  end
end
