defmodule AgenticAssistantPlatformVe.RAG.Retriever do
  import Ecto.Query
  import Pgvector.Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.RAG.Cache
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.RAG.Chunks
  alias AgenticAssistantPlatformVe.RAG.Context
  alias AgenticAssistantPlatformVe.RAG.Embeddings
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.RAG.Query
  alias AgenticAssistantPlatformVe.RAG.RetrievalScope
  alias AgenticAssistantPlatformVe.RAG.Scorer
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def retrieve_products(scope, text, opts \\ [])

  def retrieve_products(%Scope{} = scope, text, opts) when is_binary(text) do
    with {:ok, query} <- Query.new(scope, text, opts) do
      do_retrieve_products(query, opts)
    end
  end

  def retrieve_products(%RuntimeScope{} = scope, text, opts) when is_binary(text) do
    with {:ok, query} <- Query.new(scope, text, opts) do
      do_retrieve_products(query, opts)
    end
  end

  def do_retrieve_products(%Query{} = query, opts) do
    cond do
      not Query.searchable?(query) ->
        {:ok, Context.empty(query)}

      RetrievalScope.empty?(query.retrieval_scope) ->
        {:ok, Context.empty(query, %{"retrieval_scope_empty" => true})}

      use_chunks?(opts) ->
        chunk_context_with_fallback(query, opts)

      true ->
        {:ok, product_document_context(query, opts)}
    end
  end

  defp chunk_context_with_fallback(%Query{} = query, opts) do
    cache_version = Chunks.cache_version(query.retrieval_scope)
    cache_key = Cache.key(query, cache_version, opts)

    case Cache.get(cache_key, opts) do
      {:hit, %Context{} = context} ->
        {:ok, put_cache_metadata(context, "hit")}

      :miss ->
        context = chunk_context(query, opts)

        if context.results == [] do
          {:ok, product_document_context(query, opts)}
        else
          Cache.put(cache_key, context, opts)
          {:ok, put_cache_metadata(context, "miss")}
        end
    end
  end

  defp chunk_context(%Query{} = query, opts) do
    sparse_entries = sparse_chunk_entries(query)
    {dense_entries, dense_metadata} = maybe_dense_chunk_entries(query, opts)

    entries =
      dense_entries
      |> Kernel.++(sparse_entries)
      |> merge_chunk_entries()

    results =
      entries
      |> Scorer.score(opts)
      |> merge_results()
      |> Enum.take(query.top_k)
      |> preload_product_connections()

    Context.from_results(query, results,
      retrieval_mode: retrieval_mode(dense_entries, sparse_entries),
      metadata: Map.merge(%{"source" => "rag_chunks"}, dense_metadata)
    )
  end

  defp product_document_context(%Query{} = query, opts) do
    lexical_results = lexical_results(query)
    {vector_results, vector_metadata} = maybe_vector_results(query, opts)

    results =
      vector_results
      |> Kernel.++(lexical_results)
      |> merge_results()
      |> Enum.take(query.top_k)
      |> preload_product_connections()

    Context.from_results(query, results,
      retrieval_mode: retrieval_mode(vector_results, lexical_results),
      metadata: Map.merge(%{"source" => "catalog_products"}, vector_metadata)
    )
  end

  defp sparse_chunk_entries(%Query{} = query) do
    search = query.text_redacted
    limit = query.top_k * 3

    Chunk
    |> join(:inner, [chunk], product in ProductDocument,
      on: product.id == chunk.catalog_product_id
    )
    |> scope_chunk_products(query)
    |> where(
      [chunk, product],
      chunk.chunk_status == "active" and product.catalog_status == "active"
    )
    |> where(
      [_chunk, _product],
      fragment("search_vector @@ websearch_to_tsquery('simple', ?)", ^search)
    )
    |> select(
      [chunk, product],
      {chunk, product,
       fragment("ts_rank_cd(search_vector, websearch_to_tsquery('simple', ?))", ^search)}
    )
    |> order_by(
      [chunk, product],
      desc: fragment("ts_rank_cd(search_vector, websearch_to_tsquery('simple', ?))", ^search),
      desc: product.popularity_score,
      asc: product.name,
      asc: chunk.id
    )
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(fn {chunk, product, score} ->
      %{
        chunk: chunk,
        product: product,
        dense_score: 0.0,
        sparse_score: normalize_rank(score),
        retrieval_mode: "lexical"
      }
    end)
  end

  defp maybe_dense_chunk_entries(%Query{} = query, opts) do
    if RetrievalScope.organization?(query.retrieval_scope) do
      {[], %{"embedding_status" => "skipped", "embedding_skip_reason" => "organization_scope"}}
    else
      maybe_tenant_dense_chunk_entries(query, opts)
    end
  end

  defp maybe_tenant_dense_chunk_entries(%Query{} = query, opts) do
    cond do
      is_nil(query.tenant_scope) ->
        {[],
         %{"embedding_status" => "skipped", "embedding_skip_reason" => "tenant_scope_missing"}}

      Keyword.get(opts, :use_embeddings, true) ->
        case Embeddings.embed_texts(query.tenant_scope, [query.text_redacted], opts) do
          {:ok, response} ->
            [vector] = response.vectors

            {dense_chunk_entries(query, vector),
             %{
               "embedding_status" => "succeeded",
               "embedding_provider" => response.provider,
               "embedding_model" => response.model
             }}

          {:error, error} ->
            {[],
             %{"embedding_status" => "failed", "embedding_error_type" => to_error_type(error)}}
        end

      true ->
        {[], %{"embedding_status" => "disabled"}}
    end
  end

  defp dense_chunk_entries(%Query{} = query, vector) do
    query_vector = Pgvector.new(vector)
    limit = query.top_k * 3

    Chunk
    |> join(:inner, [chunk], product in ProductDocument,
      on: product.id == chunk.catalog_product_id
    )
    |> scope_chunk_products(query)
    |> where(
      [chunk, product],
      chunk.chunk_status == "active" and product.catalog_status == "active"
    )
    |> where([chunk, _product], chunk.embedding_status == "ready")
    |> where([chunk, _product], not is_nil(chunk.embedding))
    |> select([chunk, product], {chunk, product, cosine_distance(chunk.embedding, ^query_vector)})
    |> order_by([chunk, product],
      asc: cosine_distance(chunk.embedding, ^query_vector),
      desc: product.popularity_score,
      asc: product.name,
      asc: chunk.id
    )
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(fn {chunk, product, distance} ->
      %{
        chunk: chunk,
        product: product,
        dense_score: 1.0 - normalize_distance(distance),
        sparse_score: 0.0,
        retrieval_mode: "vector"
      }
    end)
  end

  defp lexical_results(%Query{} = query) do
    search = query.text_redacted
    pattern = "%" <> escape_like(search) <> "%"
    limit = query.top_k

    ProductDocument
    |> scope_products(query)
    |> where([product], product.catalog_status == "active")
    |> where(
      [product],
      ilike(product.searchable_text, ^pattern) or ilike(product.name, ^pattern) or
        product.sku == ^search or
        fragment("similarity(?, ?) > 0.05", product.searchable_text, ^search)
    )
    |> select(
      [product],
      {product,
       fragment(
         """
         similarity(?, ?) +
         CASE WHEN lower(coalesce(?, '')) = lower(?) THEN 1.0 ELSE 0 END +
         CASE WHEN ? ILIKE ? THEN 0.5 ELSE 0 END +
         CASE WHEN coalesce(?, '') ILIKE ? THEN 0.25 ELSE 0 END
         """,
         product.searchable_text,
         ^search,
         product.sku,
         ^search,
         product.name,
         ^pattern,
         product.slug,
         ^pattern
       )}
    )
    |> order_by(
      [product],
      desc:
        fragment(
          """
          similarity(?, ?) +
          CASE WHEN lower(coalesce(?, '')) = lower(?) THEN 1.0 ELSE 0 END +
          CASE WHEN ? ILIKE ? THEN 0.5 ELSE 0 END +
          CASE WHEN coalesce(?, '') ILIKE ? THEN 0.25 ELSE 0 END
          """,
          product.searchable_text,
          ^search,
          product.sku,
          ^search,
          product.name,
          ^pattern,
          product.slug,
          ^pattern
        ),
      desc: product.popularity_score,
      asc: product.name,
      asc: product.id
    )
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(fn {product, score} -> ProductResult.new(product, score, "lexical") end)
  end

  defp maybe_vector_results(%Query{} = query, opts) do
    if RetrievalScope.organization?(query.retrieval_scope) do
      {[], %{"embedding_status" => "skipped", "embedding_skip_reason" => "organization_scope"}}
    else
      maybe_tenant_vector_results(query, opts)
    end
  end

  defp maybe_tenant_vector_results(%Query{} = query, opts) do
    cond do
      is_nil(query.tenant_scope) ->
        {[],
         %{"embedding_status" => "skipped", "embedding_skip_reason" => "tenant_scope_missing"}}

      Keyword.get(opts, :use_embeddings, true) ->
        case Embeddings.embed_texts(query.tenant_scope, [query.text_redacted], opts) do
          {:ok, response} ->
            [vector] = response.vectors
            {vector_results(query, vector), %{"embedding_status" => "succeeded"}}

          {:error, error} ->
            {[],
             %{"embedding_status" => "failed", "embedding_error_type" => to_error_type(error)}}
        end

      true ->
        {[], %{"embedding_status" => "disabled"}}
    end
  end

  defp vector_results(%Query{} = query, vector) do
    query_vector = Pgvector.new(vector)
    limit = query.top_k

    ProductDocument
    |> scope_products(query)
    |> where([product], product.catalog_status == "active")
    |> where([product], product.embedding_status == "ready")
    |> where([product], not is_nil(product.embedding))
    |> select([product], {product, cosine_distance(product.embedding, ^query_vector)})
    |> order_by([product],
      asc: cosine_distance(product.embedding, ^query_vector),
      asc: product.name,
      asc: product.id
    )
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(fn {product, distance} ->
      ProductResult.new(product, 1.0 - normalize_distance(distance), "vector")
    end)
  end

  defp merge_results(results) do
    results
    |> Enum.reduce(%{}, fn %ProductResult{} = result, acc ->
      Map.update(acc, result.product.id, result, fn existing ->
        if result.score > existing.score do
          %{result | retrieval_mode: merged_mode(existing.retrieval_mode, result.retrieval_mode)}
        else
          %{
            existing
            | retrieval_mode: merged_mode(existing.retrieval_mode, result.retrieval_mode)
          }
        end
      end)
    end)
    |> Map.values()
    |> Enum.sort_by(fn result -> {-result.score, result.product.name, result.product.id} end)
  end

  defp preload_product_connections([]), do: []

  defp preload_product_connections(results) do
    products =
      results
      |> Enum.map(& &1.product)
      |> Repo.preload([:ecommerce_connection_setting, :tenant])
      |> Map.new(&{&1.id, &1})

    Enum.map(results, fn %ProductResult{} = result ->
      %{result | product: Map.get(products, result.product.id, result.product)}
    end)
  end

  defp merge_chunk_entries(entries) do
    entries
    |> Enum.reduce(%{}, fn entry, acc ->
      Map.update(acc, entry.chunk.id, entry, fn existing ->
        %{
          existing
          | dense_score: max(existing.dense_score, entry.dense_score),
            sparse_score: max(existing.sparse_score, entry.sparse_score),
            retrieval_mode: merged_mode(existing.retrieval_mode, entry.retrieval_mode)
        }
      end)
    end)
    |> Map.values()
  end

  defp retrieval_mode([], []), do: "none"
  defp retrieval_mode([], _lexical), do: "lexical"
  defp retrieval_mode(_vector, []), do: "vector"
  defp retrieval_mode(_vector, _lexical), do: "hybrid"

  defp merged_mode("vector", "lexical"), do: "hybrid"
  defp merged_mode("lexical", "vector"), do: "hybrid"
  defp merged_mode(existing, _new), do: existing

  defp normalize_distance(%Decimal{} = distance), do: Decimal.to_float(distance)
  defp normalize_distance(distance) when is_float(distance), do: distance
  defp normalize_distance(distance) when is_integer(distance), do: distance * 1.0
  defp normalize_distance(_distance), do: 1.0

  defp normalize_rank(%Decimal{} = rank), do: Decimal.to_float(rank) |> normalize_rank()
  defp normalize_rank(rank) when is_float(rank), do: rank / (rank + 1.0)
  defp normalize_rank(rank) when is_integer(rank), do: normalize_rank(rank * 1.0)
  defp normalize_rank(_rank), do: 0.0

  defp put_cache_metadata(%Context{} = context, status) do
    %{context | metadata: Map.put(context.metadata || %{}, "cache_status", status)}
  end

  defp use_chunks?(opts) do
    Keyword.get(opts, :use_chunks, rag_config()[:use_chunks] != false)
  end

  defp scope_chunk_products(queryable, %Query{
         retrieval_scope: %RetrievalScope{scope_type: "tenant", tenant_id: tenant_id}
       }) do
    queryable
    |> where([chunk, _product], chunk.tenant_id == ^tenant_id)
    |> where([_chunk, product], product.tenant_id == ^tenant_id)
  end

  defp scope_chunk_products(queryable, %Query{
         retrieval_scope: %RetrievalScope{
           scope_type: "organization",
           allowed_tenant_ids: tenant_ids
         }
       }) do
    queryable
    |> where([chunk, _product], chunk.tenant_id in ^tenant_ids)
    |> where([_chunk, product], product.tenant_id in ^tenant_ids)
  end

  defp scope_products(queryable, %Query{
         retrieval_scope: %RetrievalScope{scope_type: "tenant", tenant_id: tenant_id}
       }) do
    where(queryable, [product], product.tenant_id == ^tenant_id)
  end

  defp scope_products(queryable, %Query{
         retrieval_scope: %RetrievalScope{
           scope_type: "organization",
           allowed_tenant_ids: tenant_ids
         }
       }) do
    where(queryable, [product], product.tenant_id in ^tenant_ids)
  end

  defp to_error_type(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp to_error_type(error), do: inspect(error)

  defp escape_like(value) do
    value
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end

  defp rag_config, do: Application.get_env(:agentic_assistant_platform_ve, :rag, [])
end
