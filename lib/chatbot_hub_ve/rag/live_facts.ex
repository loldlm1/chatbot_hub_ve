defmodule ChatbotHubVe.RAG.LiveFacts do
  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.Ecommerce.ConnectionSetting
  alias ChatbotHubVe.RAG.Context
  alias ChatbotHubVe.RAG.ProductResult
  alias ChatbotHubVe.Tenants.Scope

  def enrich(%Scope{} = scope, %Context{} = context, %ConnectionSetting{} = setting, opts)
      when is_list(opts) do
    case Ecommerce.resolve_connection_token(scope, setting) do
      {:ok, token} -> enrich(scope, context, setting, token, opts)
      {:error, :not_found} -> {:error, :not_found}
      {:error, _reason} -> {:ok, %{context | live_facts_status: "skipped"}}
    end
  end

  def enrich(%Scope{}, %Context{} = context, _setting, opts) when is_list(opts),
    do: {:ok, %{context | live_facts_status: "unavailable"}}

  def enrich(scope, context, setting, token), do: enrich(scope, context, setting, token, [])

  def enrich(
        %Scope{} = scope,
        %Context{} = context,
        %ConnectionSetting{} = setting,
        token,
        opts
      ) do
    cond do
      context.results == [] ->
        {:ok, %{context | live_facts_status: "skipped"}}

      not is_binary(token) or token == "" ->
        {:ok, %{context | live_facts_status: "skipped"}}

      true ->
        do_enrich(scope, context, setting, token, opts)
    end
  end

  def enrich(%Scope{}, %Context{} = context, _setting, _token, _opts),
    do: {:ok, %{context | live_facts_status: "unavailable"}}

  defp do_enrich(
         %Scope{} = scope,
         %Context{} = context,
         %ConnectionSetting{} = setting,
         token,
         opts
       ) do
    live_facts_limit = live_facts_limit(opts)

    with {:ok, connection} <- Ecommerce.build_connection(scope, setting, token, opts),
         products = product_identifiers(context.results, live_facts_limit),
         {:ok, live_facts} <- Ecommerce.live_facts(connection, products, opts) do
      live_facts_by_external_id = Map.new(live_facts, &{&1.external_id, &1})

      results =
        Enum.map(context.results, fn %ProductResult{} = result ->
          ProductResult.with_live_fact(
            result,
            Map.get(live_facts_by_external_id, result.product.external_id)
          )
        end)

      status = if length(live_facts) == length(products), do: "succeeded", else: "partial"
      {:ok, Context.with_live_facts(context, results, status)}
    else
      {:error, :not_found} ->
        {:error, :not_found}

      {:error, _reason} ->
        {:ok, %{context | live_facts_status: "failed"}}
    end
  end

  defp product_identifiers(results, limit) do
    results
    |> Enum.take(limit)
    |> Enum.map(fn result ->
      %{
        external_id: result.product.external_id,
        sku: result.product.sku
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
      |> Map.new()
    end)
  end

  defp live_facts_limit(opts) do
    opts
    |> Keyword.get(:live_facts_limit, 5)
    |> normalize_limit()
  end

  defp normalize_limit(value) when is_integer(value), do: value |> max(1) |> min(5)
  defp normalize_limit(_value), do: 5
end
