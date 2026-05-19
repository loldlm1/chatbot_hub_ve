defmodule ChatbotHubVe.LLM.ToolPlanExecutor do
  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Catalog.ProductDocument
  alias ChatbotHubVe.Ecommerce.LiveFact
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.ToolExecutor
  alias ChatbotHubVe.RAG
  alias ChatbotHubVe.RAG.Context, as: RAGContext
  alias ChatbotHubVe.RAG.LiveFacts
  alias ChatbotHubVe.RAG.ProductResult
  alias ChatbotHubVe.RAG.Query
  alias ChatbotHubVe.Tenants.Scope

  @max_candidates 5
  @live_fact_candidate_limit 3

  def execute(scope, base_context, tool_plan, opts \\ [])

  def execute(%Scope{} = scope, base_context, tool_plan, opts)
      when is_list(tool_plan) do
    state =
      Enum.reduce(tool_plan, initial_state(), fn tool_request, state ->
        execute_tool(scope, tool_request, opts, state)
      end)

    {:ok, build_result(scope, base_context, tool_plan, state, opts)}
  end

  def execute(%Scope{}, _base_context, _tool_plan, _opts),
    do: {:error, Error.invalid_request("Invalid tool plan")}

  defp initial_state do
    %{results: [], facts: [], summaries: [], failed_count: 0}
  end

  defp execute_tool(
         %Scope{} = scope,
         %{tool: "search_products", arguments: %{"query" => query} = arguments},
         opts,
         state
       ) do
    limit = normalize_limit(arguments["limit"])

    case RAG.retrieve_products(scope, query, Keyword.put(opts, :top_k, limit)) do
      {:ok, %RAGContext{} = context} ->
        results = Enum.map(context.results, &boost_tool_result(&1, "tool_search"))

        put_success(state, "search_products", %{
          "query" => query,
          "result_count" => length(results),
          "products" => safe_products(results)
        })
        |> Map.update!(:results, &(&1 ++ results))

      {:error, reason} ->
        put_failure(state, "search_products", reason)
    end
  end

  defp execute_tool(
         %Scope{} = scope,
         %{tool: "get_product_context", arguments: %{"external_id" => external_id}},
         _opts,
         state
       ) do
    case get_product_by_external_id(scope, external_id) do
      %ProductDocument{} = product ->
        result = ProductResult.new(product, 1.0, "tool_context")

        put_success(state, "get_product_context", %{
          "external_id" => external_id,
          "result_count" => 1,
          "products" => safe_products([result])
        })
        |> Map.update!(:results, &(&1 ++ [result]))

      nil ->
        put_failure(state, "get_product_context", :not_found)
    end
  end

  defp execute_tool(
         %Scope{} = scope,
         %{tool: "get_live_facts", arguments: arguments},
         opts,
         state
       ) do
    case ToolExecutor.execute(scope, "get_live_facts", arguments, opts) do
      {:ok, %{"facts" => facts}} ->
        put_success(state, "get_live_facts", %{
          "fact_count" => length(facts),
          "products" => Enum.map(facts, &Map.take(&1, ["external_id", "sku"]))
        })
        |> Map.update!(:facts, fn existing_facts ->
          existing_facts ++ Enum.map(facts, &live_fact_from_map/1)
        end)

      {:error, reason} ->
        put_failure(state, "get_live_facts", reason)
    end
  end

  defp execute_tool(_scope, %{tool: tool}, _opts, state) do
    put_failure(state, tool || "unknown", :invalid_tool)
  end

  defp build_result(scope, base_context, tool_plan, state, opts) do
    base_context = base_context || empty_context(scope, tool_plan)
    results = apply_live_facts(state.results, state.facts)

    grounding_context =
      if match?(%RAGContext{}, base_context) do
        RAGContext.merge_results(base_context, results,
          retrieval_mode: "server_tools",
          live_facts_status: base_context.live_facts_status,
          metadata: %{
            "server_tool_names" => Enum.map(tool_plan, & &1.tool),
            "server_tool_result_count" => length(results),
            "server_tool_failed_count" => state.failed_count
          }
        )
      else
        nil
      end

    grounding_context = maybe_enrich_live_facts(scope, grounding_context, opts)
    tool_results = tool_summaries(state.summaries, results, grounding_context)

    %{
      grounding_context: grounding_context,
      tool_results: tool_results,
      tool_names: tool_names(tool_results),
      tool_result_count: length(results),
      failed_tool_count: state.failed_count,
      candidate_count: candidate_count(grounding_context)
    }
  end

  defp empty_context(%Scope{} = scope, tool_plan) do
    query_text =
      tool_plan
      |> Enum.find_value(fn
        %{tool: "search_products", arguments: %{"query" => query}} -> query
        _tool -> nil
      end)
      |> Kernel.||("server tool results")

    with {:ok, query} <- Query.new(scope, query_text, top_k: @max_candidates) do
      RAGContext.from_results(query, [], retrieval_mode: "none")
    end
  end

  defp get_product_by_external_id(%Scope{} = scope, external_id) do
    scope
    |> Catalog.list_products(catalog_status: "active")
    |> Enum.find(&(&1.external_id == external_id))
  end

  defp put_success(state, tool, summary) do
    Map.update!(state, :summaries, fn summaries ->
      summaries ++ [Map.merge(%{"tool" => tool, "status" => "succeeded"}, summary)]
    end)
  end

  defp put_failure(state, tool, reason) do
    state
    |> Map.update!(:failed_count, &(&1 + 1))
    |> Map.update!(:summaries, fn summaries ->
      summaries ++
        [
          %{
            "tool" => tool,
            "status" => "failed",
            "error_type" => safe_error_type(reason)
          }
        ]
    end)
  end

  defp boost_tool_result(%ProductResult{} = result, retrieval_mode) do
    %{
      result
      | score: min(result.score + 0.25, 1.0),
        retrieval_mode: retrieval_mode
    }
  end

  defp safe_products(results) do
    results
    |> Enum.take(@max_candidates)
    |> Enum.map(fn %ProductResult{product: product} ->
      %{
        "external_id" => product.external_id,
        "sku" => product.sku,
        "title" => product.name
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
      |> Map.new()
    end)
  end

  defp live_fact_from_map(%{} = fact) do
    %LiveFact{
      external_id: fact["external_id"],
      sku: fact["sku"],
      in_stock: fact["in_stock"],
      purchasable: fact["purchasable"],
      available: fact["available"],
      currency: fact["currency"],
      price: fact["price"],
      reference_currency:
        get_in(fact, ["price_reference", "reference_currency"]) || fact["reference_currency"],
      reference_price:
        get_in(fact, ["price_reference", "reference_price"]) || fact["reference_price"],
      exchange_rate: get_in(fact, ["price_reference", "exchange_rate"]) || fact["exchange_rate"],
      exchange_rate_updated_at:
        parse_datetime(
          get_in(fact, ["price_reference", "exchange_rate_updated_at"]) ||
            fact["exchange_rate_updated_at"]
        ),
      price_updated_at:
        parse_datetime(
          get_in(fact, ["price_reference", "price_updated_at"]) || fact["price_updated_at"]
        ),
      updated_at: parse_datetime(fact["updated_at"]) || DateTime.utc_now()
    }
  end

  defp apply_live_facts(results, []), do: results

  defp apply_live_facts(results, facts) do
    facts_by_external_id = Map.new(facts, &{&1.external_id, &1})

    Enum.map(results, fn %ProductResult{} = result ->
      ProductResult.with_live_fact(
        result,
        Map.get(facts_by_external_id, result.product.external_id)
      )
    end)
  end

  defp maybe_enrich_live_facts(_scope, nil, _opts), do: nil

  defp maybe_enrich_live_facts(%Scope{} = scope, %RAGContext{} = context, opts) do
    case Keyword.get(opts, :live_facts) do
      %{setting: setting, token: token} -> enrich_live_facts(scope, context, setting, token, opts)
      [setting: setting, token: token] -> enrich_live_facts(scope, context, setting, token, opts)
      %{setting: setting} -> enrich_live_facts(scope, context, setting, opts)
      [setting: setting] -> enrich_live_facts(scope, context, setting, opts)
      _other -> context
    end
  end

  defp enrich_live_facts(scope, context, setting, token, opts) do
    case LiveFacts.enrich(scope, context, setting, token, live_facts_opts(opts)) do
      {:ok, enriched} -> enriched
      {:error, _reason} -> context
    end
  end

  defp enrich_live_facts(scope, context, setting, opts) do
    case LiveFacts.enrich(scope, context, setting, live_facts_opts(opts)) do
      {:ok, enriched} -> enriched
      {:error, _reason} -> context
    end
  end

  defp live_facts_opts(opts) do
    Keyword.put_new(opts, :live_facts_limit, @live_fact_candidate_limit)
  end

  defp tool_summaries(summaries, results, grounding_context) do
    summaries
    |> append_product_context_summary(results)
    |> append_live_facts_summary(grounding_context)
  end

  defp append_product_context_summary(summaries, []), do: summaries

  defp append_product_context_summary(summaries, results) do
    summaries ++
      [
        %{
          "tool" => "get_product_context",
          "status" => "succeeded",
          "result_count" => min(length(results), @max_candidates),
          "products" => safe_products(results)
        }
      ]
  end

  defp append_live_facts_summary(summaries, %RAGContext{} = context)
       when context.live_facts_status in ["succeeded", "partial", "failed", "unavailable"] do
    facted_products =
      context.results
      |> Enum.filter(& &1.live_fact)
      |> Enum.take(@live_fact_candidate_limit)
      |> safe_products()

    summaries ++
      [
        %{
          "tool" => "get_live_facts",
          "status" => context.live_facts_status,
          "candidate_limit" => @live_fact_candidate_limit,
          "fact_count" => length(facted_products),
          "products" => facted_products
        }
      ]
  end

  defp append_live_facts_summary(summaries, _context), do: summaries

  defp tool_names(tool_results) do
    tool_results
    |> Enum.map(& &1["tool"])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp candidate_count(%RAGContext{} = context), do: length(context.citations)
  defp candidate_count(_context), do: 0

  defp normalize_limit(value) when is_integer(value), do: value |> max(1) |> min(@max_candidates)
  defp normalize_limit(_value), do: @max_candidates

  defp parse_datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> datetime
      _other -> nil
    end
  end

  defp parse_datetime(_value), do: nil

  defp safe_error_type(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp safe_error_type(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error_type(_reason), do: "unknown"
end
