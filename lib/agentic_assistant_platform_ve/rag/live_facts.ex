defmodule AgenticAssistantPlatformVe.RAG.LiveFacts do
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.RAG.Context
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @doc "Enriches only current authorized retrieved products through fresh TLS-only registrations."
  def enrich_retrieved(scope, context, opts \\ [])

  def enrich_retrieved(%Scope{tenant_id: id}, %Context{} = context, opts),
    do: enrich_current([id], context, opts)

  def enrich_retrieved(%RuntimeScope{allowed_tenant_ids: ids}, %Context{} = context, opts),
    do: enrich_current(ids, context, opts)

  defp enrich_current(ids, context, opts) do
    if length(context.results) <= 5 and Enum.all?(context.results, &(&1.product.tenant_id in ids)) do
      opts =
        Keyword.merge(Keyword.take(opts, [:receive_timeout, :connect_timeout]),
          runtime_transport: true,
          live_facts_limit: 5
        )

      opts =
        opts
        |> Keyword.put_new(:receive_timeout, 1_500)
        |> Keyword.put_new(:connect_timeout, 1_000)

      do_enrich_grouped(ids, context, opts)
    else
      {:error, :evidence_scope_unavailable}
    end
  end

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

  def enrich(%RuntimeScope{scope_type: "organization"} = scope, %Context{} = context, opts)
      when is_list(opts) do
    cond do
      context.results == [] ->
        {:ok, %{context | live_facts_status: "skipped"}}

      scope.allowed_tenant_ids == [] ->
        {:ok, %{context | live_facts_status: "unavailable"}}

      true ->
        do_enrich_organization(scope, context, opts)
    end
  end

  def enrich(%RuntimeScope{}, %Context{} = context, _opts),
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

  defp do_enrich_organization(%RuntimeScope{} = scope, %Context{} = context, opts) do
    do_enrich_grouped(scope.allowed_tenant_ids, context, opts)
  end

  defp do_enrich_grouped(allowed_tenant_ids, %Context{} = context, opts) do
    live_facts_limit = live_facts_limit(opts)

    entries =
      context.results
      |> preload_result_sources()
      |> Enum.take(live_facts_limit)
      |> Enum.with_index()
      |> Enum.filter(fn {%ProductResult{} = result, _index} ->
        result.product.tenant_id in allowed_tenant_ids
      end)

    groups =
      Enum.group_by(entries, fn {%ProductResult{} = result, _index} ->
        {result.product.tenant_id, result.product.ecommerce_connection_setting_id}
      end)

    {facts_by_index, stats} =
      Enum.reduce(
        groups,
        {%{}, %{attempted: 0, succeeded: 0, failed: 0, missing: 0, partial: 0}},
        fn {_group_key, group_entries}, {facts_acc, stats_acc} ->
          case fetch_group_live_facts(group_entries, opts) do
            {:ok, group_facts, requested_count} ->
              facts_acc = Map.merge(facts_acc, group_facts)

              stats_acc =
                stats_acc
                |> Map.update!(:attempted, &(&1 + requested_count))
                |> Map.update!(:succeeded, &(&1 + map_size(group_facts)))
                |> maybe_count_partial(map_size(group_facts), requested_count)

              {facts_acc, stats_acc}

            {:error, :missing_connection} ->
              {facts_acc, Map.update!(stats_acc, :missing, &(&1 + length(group_entries)))}

            {:error, _reason} ->
              {facts_acc, Map.update!(stats_acc, :failed, &(&1 + length(group_entries)))}
          end
        end
      )

    results =
      context.results
      |> preload_result_sources()
      |> Enum.with_index()
      |> Enum.map(fn {%ProductResult{} = result, index} ->
        ProductResult.with_live_fact(result, Map.get(facts_by_index, index))
      end)

    {:ok, Context.with_live_facts(context, results, organization_status(stats))}
  end

  defp fetch_group_live_facts(group_entries, opts) do
    case List.first(group_entries) do
      {%ProductResult{
         product: %{
           tenant: %Tenant{} = tenant,
           ecommerce_connection_setting: %ConnectionSetting{} = setting
         }
       }, _index} ->
        tenant_scope = Scope.from_tenant(tenant)

        with {:ok, connection} <- group_connection(tenant_scope, setting, opts),
             products = group_product_identifiers(group_entries),
             {:ok, live_facts} <- Ecommerce.live_facts(connection, products, opts) do
          facts_by_external_id = Map.new(live_facts, &{&1.external_id, &1})

          facts_by_index =
            group_entries
            |> Enum.reduce(%{}, fn {%ProductResult{} = result, index}, acc ->
              case Map.get(facts_by_external_id, result.product.external_id) do
                nil -> acc
                live_fact -> Map.put(acc, index, live_fact)
              end
            end)

          {:ok, facts_by_index, length(products)}
        else
          {:error, reason} -> {:error, reason}
        end

      _other ->
        {:error, :missing_connection}
    end
  end

  defp group_connection(scope, setting, opts) do
    if Keyword.get(opts, :runtime_transport, false) do
      Ecommerce.runtime_connection(scope, setting.id, opts)
    else
      with {:ok, token} <- Ecommerce.resolve_connection_token(scope, setting),
           do: Ecommerce.build_connection(scope, setting, token, opts)
    end
  end

  defp preload_result_sources(results) do
    products =
      results
      |> Enum.map(& &1.product)
      |> Repo.preload([:tenant, :ecommerce_connection_setting])
      |> Map.new(&{&1.id, &1})

    Enum.map(results, fn %ProductResult{} = result ->
      %{result | product: Map.get(products, result.product.id, result.product)}
    end)
  end

  defp group_product_identifiers(group_entries) do
    Enum.map(group_entries, fn {%ProductResult{} = result, _index} ->
      product_identifier(result)
    end)
  end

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

  defp maybe_count_partial(stats, received_count, requested_count)
       when received_count < requested_count,
       do: Map.update!(stats, :partial, &(&1 + 1))

  defp maybe_count_partial(stats, _received_count, _requested_count), do: stats

  defp organization_status(%{attempted: 0, failed: 0, missing: missing}) when missing > 0,
    do: "unavailable"

  defp organization_status(%{succeeded: 0, failed: failed}) when failed > 0, do: "failed"

  defp organization_status(%{attempted: 0}), do: "skipped"

  defp organization_status(%{failed: failed, missing: missing, partial: partial})
       when failed > 0 or missing > 0 or partial > 0,
       do: "partial"

  defp organization_status(_stats), do: "succeeded"

  defp live_facts_limit(opts) do
    opts
    |> Keyword.get(:live_facts_limit, 5)
    |> normalize_limit()
  end

  defp normalize_limit(value) when is_integer(value), do: value |> max(1) |> min(5)
  defp normalize_limit(_value), do: 5
end
