defmodule AgenticAssistantPlatformVe.RAG.Scorer do
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.RAG.ProductResult

  @default_weights %{
    dense: 0.55,
    sparse: 0.30,
    business: 0.10,
    freshness_stock: 0.05
  }

  def score(entries, opts \\ []) when is_list(entries) do
    weights = weights(opts)

    max_chunks_per_product =
      Keyword.get(opts, :max_chunks_per_product, rag_config()[:max_chunks_per_product] || 2)

    entries
    |> Enum.map(&score_entry(&1, weights))
    |> Enum.sort_by(fn entry -> {-entry.total_score, entry.product.name, entry.chunk.id || 0} end)
    |> take_chunks_per_product(max_chunks_per_product)
    |> Enum.map(&to_product_result/1)
  end

  defp score_entry(
         %{chunk: %Chunk{} = chunk, product: %ProductDocument{} = product} = entry,
         weights
       ) do
    dense = normalize_score(Map.get(entry, :dense_score, 0.0))
    sparse = normalize_score(Map.get(entry, :sparse_score, 0.0))
    business = business_score(product)
    freshness_stock = freshness_stock_score(product)

    total =
      weights.dense * dense +
        weights.sparse * sparse +
        weights.business * business +
        weights.freshness_stock * freshness_stock

    Map.merge(entry, %{
      chunk: chunk,
      product: product,
      total_score: total,
      scores: %{
        "dense" => Float.round(dense, 6),
        "sparse" => Float.round(sparse, 6),
        "business" => Float.round(business, 6),
        "freshness_stock" => Float.round(freshness_stock, 6),
        "total" => Float.round(total, 6)
      }
    })
  end

  defp take_chunks_per_product(entries, max_chunks_per_product) do
    entries
    |> Enum.reduce({%{}, []}, fn entry, {counts, acc} ->
      product_id = entry.product.id
      count = Map.get(counts, product_id, 0)

      if count < max_chunks_per_product do
        {Map.put(counts, product_id, count + 1), [entry | acc]}
      else
        {counts, acc}
      end
    end)
    |> elem(1)
    |> Enum.reverse()
  end

  defp to_product_result(entry) do
    ProductResult.new(entry.product, entry.total_score, Map.get(entry, :retrieval_mode, "hybrid"),
      chunk: entry.chunk,
      chunk_content: entry.chunk.content,
      scores: entry.scores
    )
  end

  defp business_score(%ProductDocument{} = product) do
    product.popularity_score
    |> decimal_to_float()
    |> normalize_score()
  end

  defp freshness_stock_score(%ProductDocument{} = product) do
    stock_score = if product.in_stock == true, do: 0.7, else: 0.0
    freshness_score = if recent?(product.provider_updated_at), do: 0.3, else: 0.0
    min(stock_score + freshness_score, 1.0)
  end

  defp recent?(%DateTime{} = datetime) do
    DateTime.diff(DateTime.utc_now(), datetime, :day) <= 30
  end

  defp recent?(_datetime), do: false

  defp decimal_to_float(%Decimal{} = decimal), do: Decimal.to_float(decimal)
  defp decimal_to_float(value), do: value

  defp normalize_score(score) when is_float(score), do: score |> max(0.0) |> min(1.0)

  defp normalize_score(score) when is_integer(score),
    do: score |> Kernel.*(1.0) |> normalize_score()

  defp normalize_score(_score), do: 0.0

  defp weights(opts) do
    configured =
      rag_config()
      |> Keyword.get(:retrieval_weights, [])
      |> Map.new()

    @default_weights
    |> Map.merge(configured)
    |> Map.merge(opts |> Keyword.get(:retrieval_weights, %{}) |> Map.new())
  end

  defp rag_config, do: Application.get_env(:agentic_assistant_platform_ve, :rag, [])
end
