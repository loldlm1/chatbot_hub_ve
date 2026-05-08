defmodule ChatbotHubVe.RAG.Retriever do
  import Ecto.Query
  import Pgvector.Ecto.Query

  alias ChatbotHubVe.Catalog.ProductDocument
  alias ChatbotHubVe.RAG.Context
  alias ChatbotHubVe.RAG.Embeddings
  alias ChatbotHubVe.RAG.ProductResult
  alias ChatbotHubVe.RAG.Query
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  def retrieve_products(%Scope{} = scope, text, opts \\ []) when is_binary(text) do
    with {:ok, query} <- Query.new(scope, text, opts) do
      do_retrieve_products(query, opts)
    end
  end

  def do_retrieve_products(%Query{} = query, opts) do
    if Query.searchable?(query) do
      lexical_results = lexical_results(query)
      {vector_results, vector_metadata} = maybe_vector_results(query, opts)

      results =
        vector_results
        |> Kernel.++(lexical_results)
        |> merge_results()
        |> Enum.take(query.top_k)

      {:ok,
       Context.from_results(query, results,
         retrieval_mode: retrieval_mode(vector_results, lexical_results),
         metadata: vector_metadata
       )}
    else
      {:ok, Context.empty(query)}
    end
  end

  defp lexical_results(%Query{} = query) do
    search = query.text_redacted
    pattern = "%" <> escape_like(search) <> "%"
    limit = query.top_k

    ProductDocument
    |> where([product], product.tenant_id == ^query.tenant_scope.tenant_id)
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
    if Keyword.get(opts, :use_embeddings, true) do
      case Embeddings.embed_texts(query.tenant_scope, [query.text_redacted], opts) do
        {:ok, response} ->
          [vector] = response.vectors
          {vector_results(query, vector), %{"embedding_status" => "succeeded"}}

        {:error, error} ->
          {[], %{"embedding_status" => "failed", "embedding_error_type" => to_error_type(error)}}
      end
    else
      {[], %{"embedding_status" => "disabled"}}
    end
  end

  defp vector_results(%Query{} = query, vector) do
    query_vector = Pgvector.new(vector)
    limit = query.top_k

    ProductDocument
    |> where([product], product.tenant_id == ^query.tenant_scope.tenant_id)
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

  defp to_error_type(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp to_error_type(error), do: inspect(error)

  defp escape_like(value) do
    value
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end
end
