defmodule AgenticAssistantPlatformVe.RAG.LiveFacts do
  alias AgenticAssistantPlatformVe.{Catalog, Ecommerce, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.RAG.{Context, Query}
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def enrich(%Scope{} = scope, %Context{} = context, %ConnectionSetting{} = setting, opts)
      when is_list(opts) do
    with {:ok, context, setting} <- authorize(scope, context, setting) do
      case Ecommerce.resolve_connection_token(scope, setting) do
        {:ok, token} -> enrich(scope, context, setting, token, opts)
        {:error, :not_found} -> {:error, :not_found}
        {:error, _reason} -> {:ok, %{context | live_facts_status: "skipped"}}
      end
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
    with {:ok, context, setting} <- authorize(scope, context, setting) do
      cond do
        context.results == [] -> {:ok, %{context | live_facts_status: "skipped"}}
        not is_binary(token) or token == "" -> {:ok, %{context | live_facts_status: "skipped"}}
        true -> do_enrich(scope, context, setting, token, opts)
      end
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

    with {:ok, context, setting} <- authorize(scope, context, setting),
         {:ok, connection} <- Ecommerce.build_connection(scope, setting, token, opts),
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
      {:error, reason} when reason in [:not_found, :forbidden, :tenant_inactive] ->
        {:error, reason}

      {:error, _reason} ->
        {:ok, %{context | live_facts_status: "failed"}}
    end
  end

  defp authorize(scope, context, setting) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope),
         {:ok, query} <- Query.authorize(context.query),
         true <-
           query.tenant_scope.tenant_id == scope.tenant_id and
             query.tenant_scope.tenant_public_id == scope.tenant_public_id,
         %ConnectionSetting{} = current_setting <-
           Ecommerce.get_active_connection_setting(scope, setting.id),
         {:ok, results} <- owned_results(scope, context.results, current_setting) do
      {:ok,
       Context.with_live_facts(%{context | query: query}, results, context.live_facts_status),
       current_setting}
    else
      false -> {:error, :forbidden}
      {:error, reason} when reason in [:tenant_inactive, :not_found] -> {:error, reason}
      _ -> {:error, :forbidden}
    end
  end

  defp owned_results(scope, results, setting) when is_list(results) and length(results) <= 5 do
    Enum.reduce_while(results, {:ok, []}, fn result, {:ok, acc} ->
      product = Catalog.get_product(scope, result.product.id)

      if result.product.tenant_id == scope.tenant_id and
           match?(%{catalog_status: "active", source_status: "active"}, product) and
           product.ecommerce_connection_setting_id == setting.id do
        product =
          product |> Repo.preload(:tenant) |> Map.put(:ecommerce_connection_setting, setting)

        {:cont, {:ok, [%{result | product: product} | acc]}}
      else
        {:halt, {:error, :forbidden}}
      end
    end)
    |> case do
      {:ok, results} -> {:ok, Enum.reverse(results)}
      error -> error
    end
  end

  defp owned_results(_, _, _), do: {:error, :forbidden}

  defp product_identifiers(results, limit) do
    results
    |> Enum.take(limit)
    |> Enum.map(&product_identifier/1)
  end

  defp product_identifier(%ProductResult{} = result) do
    %{
      external_id: result.product.external_id,
      sku: result.product.sku
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp live_facts_limit(opts) do
    opts
    |> Keyword.get(:live_facts_limit, 5)
    |> normalize_limit()
  end

  defp normalize_limit(value) when is_integer(value), do: value |> max(1) |> min(5)
  defp normalize_limit(_value), do: 5
end
