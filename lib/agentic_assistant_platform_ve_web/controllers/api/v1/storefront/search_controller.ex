defmodule AgenticAssistantPlatformVeWeb.Api.V1.Storefront.SearchController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Citation
  alias AgenticAssistantPlatformVe.RAG.Context
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVeWeb.Api.V1.Storefront.ErrorHelpers

  @default_limit 5
  @max_limit 5
  @max_query_length 200
  @public_citation_fields ~w(
    title
    url
    image_url
    description_excerpt
    external_id
    sku
    facts_source
    currency
    price
    price_ves
    price_usd
    reference_currency
    reference_price
    exchange_rate
    exchange_rate_updated_at
    price_updated_at
    in_stock
    available
    purchasable
  )

  def create(conn, params) do
    with {:ok, query} <- query_param(params),
         {:ok, limit} <- limit_param(params),
         {:ok, %Context{} = context} <-
           RAG.retrieve_products(conn.assigns.tenant_scope, query,
             top_k: limit,
             use_chunks: true,
             use_embeddings: false
           ) do
      json(conn, response_payload(context, query, limit))
    else
      {:error, :query_too_long} ->
        ErrorHelpers.send_error(conn, 422, "query_too_long", "Query is too long")

      {:error, :invalid_limit} ->
        ErrorHelpers.send_error(conn, 422, "invalid_limit", "Limit is invalid")

      {:error, _reason} ->
        ErrorHelpers.send_error(conn, 422, "invalid_query", "Query is invalid")
    end
  end

  defp query_param(params) do
    params
    |> Map.get("query", Map.get(params, "q"))
    |> normalize_query()
  end

  defp normalize_query(value) when is_binary(value) do
    query = String.trim(value)

    cond do
      String.length(query) > @max_query_length ->
        {:error, :query_too_long}

      searchable_length(query) < 2 ->
        {:error, :invalid_query}

      true ->
        {:ok, query}
    end
  end

  defp normalize_query(_value), do: {:error, :invalid_query}

  defp searchable_length(value) do
    value
    |> String.replace(~r/[^\p{L}\p{N}]+/u, "")
    |> String.length()
  end

  defp limit_param(params) do
    params
    |> Map.get("limit", Map.get(params, "top_k"))
    |> normalize_limit()
  end

  defp normalize_limit(nil), do: {:ok, @default_limit}

  defp normalize_limit(value) when is_integer(value) and value >= 1,
    do: {:ok, min(value, @max_limit)}

  defp normalize_limit(value) when is_integer(value), do: {:error, :invalid_limit}

  defp normalize_limit(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {limit, ""} -> normalize_limit(limit)
      _other -> {:error, :invalid_limit}
    end
  end

  defp normalize_limit(_value), do: {:error, :invalid_limit}

  defp response_payload(%Context{} = context, query, limit) do
    results = Enum.map(context.results, &result_payload/1)

    %{
      search: %{
        query: query,
        limit: limit,
        result_count: length(results),
        retrieval_mode: context.retrieval_mode
      },
      results: results
    }
  end

  defp result_payload(%ProductResult{} = result) do
    result
    |> Citation.from_result()
    |> Citation.to_map()
    |> Map.take(@public_citation_fields)
    |> Map.put("retrieval_mode", result.retrieval_mode)
  end
end
