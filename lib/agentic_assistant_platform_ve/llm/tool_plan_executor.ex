defmodule AgenticAssistantPlatformVe.LLM.ToolPlanExecutor do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.ToolExecutor
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext
  alias AgenticAssistantPlatformVe.RAG.LiveFacts
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.RAG.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @max_candidates 5
  @live_fact_candidate_limit 3
  @active_price_operators ~w(lt lte gt gte eq between)
  @trusted_price_currency_sources ~w(explicit inferred)

  def execute(scope, base_context, tool_plan, opts \\ [])

  def execute(%Scope{} = scope, base_context, tool_plan, opts)
      when is_list(tool_plan) do
    state =
      Enum.reduce(tool_plan, initial_state(), fn tool_request, state ->
        execute_tool(scope, tool_request, opts, state)
      end)

    {:ok, build_result(scope, base_context, tool_plan, state, opts)}
  end

  def execute(%RuntimeScope{} = scope, base_context, tool_plan, opts)
      when is_list(tool_plan) do
    state =
      Enum.reduce(tool_plan, initial_state(), fn tool_request, state ->
        execute_tool(scope, tool_request, opts, state)
      end)

    {:ok, build_result(scope, base_context, tool_plan, state, opts)}
  end

  def execute(_scope, _base_context, _tool_plan, _opts),
    do: {:error, Error.invalid_request("Invalid tool plan")}

  defp initial_state do
    %{results: [], facts: [], summaries: [], failed_count: 0, metadata: %{}}
  end

  defp execute_tool(
         scope,
         %{tool: "search_catalog", arguments: %{"query" => query} = arguments},
         opts,
         state
       ) do
    limit = normalize_limit(arguments["limit"])
    metadata = native_catalog_metadata(arguments)

    if ambiguous_price_filter?(metadata["price_filter"]) do
      state
      |> put_success("search_catalog", %{
        "query" => query,
        "result_count" => 0,
        "clarification_required" => "currency",
        "limitations" => ["Falta moneda explicita para comparar precios."]
      })
      |> merge_metadata(metadata)
      |> merge_metadata(%{
        "evidence_status" => "insufficient",
        "server_retrieval_status" => "price_ambiguous",
        "limitations" => ["Falta moneda explicita para comparar precios."]
      })
    else
      case RAG.retrieve_products(scope, query, Keyword.put(opts, :top_k, limit)) do
        {:ok, %RAGContext{} = context} ->
          results = Enum.map(context.results, &boost_tool_result(&1, "tool_search_catalog"))

          put_success(state, "search_catalog", %{
            "query" => query,
            "result_count" => length(results),
            "products" => safe_products(results)
          })
          |> merge_metadata(metadata)
          |> Map.update!(:results, &(&1 ++ results))

        {:error, reason} ->
          put_failure(state, "search_catalog", reason)
          |> merge_metadata(metadata)
      end
    end
  end

  defp execute_tool(
         scope,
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
         scope,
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

  defp execute_tool(
         %RuntimeScope{} = _scope,
         %{tool: "get_live_facts", arguments: arguments},
         _opts,
         state
       )
       when is_map(arguments) do
    put_success(state, "get_live_facts", %{
      "status" => "deferred_to_scope_live_facts",
      "fact_count" => 0
    })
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
          metadata:
            Map.merge(state.metadata, %{
              "server_tool_names" => Enum.map(tool_plan, & &1.tool),
              "server_tool_result_count" => length(results),
              "server_tool_failed_count" => state.failed_count
            })
        )
      else
        nil
      end

    grounding_context = maybe_enrich_live_facts(scope, grounding_context, opts)
    grounding_context = apply_native_catalog_filters(grounding_context, state.metadata)
    filtered_results = context_results(grounding_context, results)

    tool_results =
      state.summaries
      |> normalize_native_catalog_summaries(filtered_results, grounding_context)
      |> tool_summaries(filtered_results, grounding_context)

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
        %{tool: "search_catalog", arguments: %{"query" => query}} -> query
        _tool -> nil
      end)
      |> Kernel.||("server tool results")

    with {:ok, query} <- Query.new(scope, query_text, top_k: @max_candidates) do
      RAGContext.from_results(query, [], retrieval_mode: "none")
    end
  end

  defp empty_context(%RuntimeScope{} = scope, tool_plan) do
    query_text =
      tool_plan
      |> Enum.find_value(fn
        %{tool: "search_products", arguments: %{"query" => query}} -> query
        %{tool: "search_catalog", arguments: %{"query" => query}} -> query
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

  defp get_product_by_external_id(%RuntimeScope{} = scope, external_id) do
    allowed_tenant_ids = scope.allowed_tenant_ids || []

    if allowed_tenant_ids == [] do
      nil
    else
      ProductDocument
      |> where([product], product.tenant_id in ^allowed_tenant_ids)
      |> where([product], product.catalog_status == "active")
      |> where([product], product.external_id == ^external_id)
      |> limit(1)
      |> Repo.one()
    end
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

  defp merge_metadata(state, metadata) when is_map(metadata) do
    Map.update!(state, :metadata, &Map.merge(&1, metadata))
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

  defp maybe_enrich_live_facts(%RuntimeScope{} = scope, %RAGContext{} = context, opts) do
    case LiveFacts.enrich(scope, context, live_facts_opts(opts)) do
      {:ok, enriched} -> enriched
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

  defp normalize_native_catalog_summaries(summaries, filtered_results, %RAGContext{} = context) do
    Enum.map(summaries, fn
      %{"tool" => "search_catalog"} = summary ->
        metadata = context.metadata || %{}

        summary
        |> Map.put("result_count", length(filtered_results))
        |> Map.put("products", safe_products(filtered_results))
        |> maybe_put_summary("evidence_status", metadata["evidence_status"])
        |> maybe_put_summary("limitations", metadata["limitations"])

      summary ->
        summary
    end)
  end

  defp normalize_native_catalog_summaries(summaries, _filtered_results, _context), do: summaries

  defp maybe_put_summary(summary, _key, value) when value in [nil, "", [], %{}], do: summary
  defp maybe_put_summary(summary, key, value), do: Map.put(summary, key, value)

  defp context_results(%RAGContext{} = context, _fallback), do: context.results || []
  defp context_results(_context, fallback), do: fallback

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

  defp native_catalog_metadata(arguments) when is_map(arguments) do
    %{
      "native_tool_name" => "search_catalog",
      "price_filter" => normalize_price_filter(arguments["price_filter"]),
      "ranking_strategy" => normalize_ranking_strategy(arguments["ranking_strategy"]),
      "availability_required" => arguments["availability_required"] == true,
      "required_evidence" => normalize_required_evidence(arguments["required_evidence"])
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp normalize_price_filter(%{} = filter) do
    operator = filter["operator"] || "none"
    currency = filter["currency"]
    currency_source = filter["currency_source"] || "none"

    cond do
      operator == "none" ->
        %{"operator" => "none"}

      operator not in @active_price_operators ->
        %{"operator" => "none"}

      currency_source == "ambiguous" ->
        price_filter_contract(operator, filter, nil, "ambiguous")

      currency_source in @trusted_price_currency_sources and currency in ["USD", "VES"] ->
        price_filter_contract(operator, filter, currency, currency_source)

      true ->
        %{"operator" => "none", "currency_source" => "none"}
    end
  end

  defp normalize_price_filter(_filter), do: %{"operator" => "none"}

  defp price_filter_contract(operator, filter, currency, currency_source) do
    %{
      "operator" => operator,
      "amount" => normalize_decimal_text(filter["amount"]),
      "amount_max" => normalize_decimal_text(filter["amount_max"]),
      "currency" => currency,
      "currency_source" => currency_source
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp normalize_decimal_text(value) when is_binary(value), do: String.trim(value)
  defp normalize_decimal_text(value) when is_integer(value), do: Integer.to_string(value)
  defp normalize_decimal_text(%Decimal{} = value), do: Decimal.to_string(value, :normal)
  defp normalize_decimal_text(_value), do: nil

  defp normalize_ranking_strategy(strategy)
       when strategy in [
              "relevance",
              "cheapest",
              "most_expensive",
              "best_value",
              "neutral_comparison"
            ],
       do: strategy

  defp normalize_ranking_strategy(_strategy), do: "relevance"

  defp normalize_required_evidence(evidence) when is_list(evidence) do
    evidence
    |> Enum.filter(&is_binary/1)
    |> Enum.take(6)
  end

  defp normalize_required_evidence(_evidence), do: []

  defp apply_native_catalog_filters(
         %RAGContext{} = context,
         %{"native_tool_name" => "search_catalog"} = metadata
       ) do
    candidates = context.results || []

    filtered =
      candidates
      |> filter_available(metadata["availability_required"])
      |> apply_price_filter(metadata["price_filter"])
      |> apply_ranking(metadata)
      |> Enum.take(context.query.top_k)

    evidence_metadata =
      metadata
      |> Map.merge(%{
        "evidence_status" => native_evidence_status(candidates, filtered, metadata),
        "server_retrieval_status" =>
          native_server_retrieval_status(candidates, filtered, metadata),
        "candidate_count" => length(candidates),
        "matched_count" => length(filtered),
        "filtered_count" => max(length(candidates) - length(filtered), 0),
        "retrieved_candidate_count" => length(candidates),
        "usable_match_count" => length(filtered),
        "filtered_out_count" => max(length(candidates) - length(filtered), 0),
        "ranking_basis" => ranking_basis(metadata),
        "limitations" => native_limitations(candidates, filtered, metadata)
      })
      |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
      |> Map.new()

    context.query
    |> RAGContext.from_results(filtered,
      retrieval_mode: context.retrieval_mode,
      live_facts_status: context.live_facts_status,
      metadata: Map.merge(context.metadata || %{}, evidence_metadata)
    )
    |> RAGContext.with_trace(context.trace_public_id)
  end

  defp apply_native_catalog_filters(context, _metadata), do: context

  defp filter_available(results, true), do: Enum.filter(results, &product_available?/1)
  defp filter_available(results, _availability_required), do: results

  defp apply_price_filter(results, %{"operator" => operator} = price_filter)
       when operator in @active_price_operators do
    currency = price_filter["currency"]

    if currency in ["USD", "VES"] do
      Enum.filter(results, fn result ->
        case comparable_price(result, currency) do
          %Decimal{} = price -> price_matches?(price, price_filter)
          nil -> false
        end
      end)
    else
      []
    end
  end

  defp apply_price_filter(results, _price_filter), do: results

  defp apply_ranking(results, %{"ranking_strategy" => "cheapest"} = metadata),
    do: sort_by_price(results, price_currency(metadata), :asc)

  defp apply_ranking(results, %{"ranking_strategy" => "most_expensive"} = metadata),
    do: sort_by_price(results, price_currency(metadata), :desc)

  defp apply_ranking(results, %{"ranking_strategy" => "best_value"} = metadata) do
    currency = price_currency(metadata)

    Enum.sort_by(results, fn result ->
      price = comparable_price(result, currency)

      {
        if(product_available?(result), do: 0, else: 1),
        if(is_nil(price), do: 1, else: 0),
        decimal_sort_key(price, :asc),
        -result.score
      }
    end)
  end

  defp apply_ranking(results, _metadata), do: results

  defp sort_by_price(results, nil, direction) do
    Enum.sort_by(results, fn result ->
      result
      |> comparable_price(nil)
      |> decimal_sort_key(direction)
    end)
  end

  defp sort_by_price(results, currency, direction) do
    Enum.sort_by(results, fn result ->
      result
      |> comparable_price(currency)
      |> decimal_sort_key(direction)
    end)
  end

  defp decimal_sort_key(nil, _direction), do: 9.9e18
  defp decimal_sort_key(%Decimal{} = decimal, :asc), do: Decimal.to_float(decimal)
  defp decimal_sort_key(%Decimal{} = decimal, :desc), do: -Decimal.to_float(decimal)

  defp ambiguous_price_filter?(%{"operator" => operator} = filter)
       when operator in @active_price_operators do
    filter["currency"] not in ["USD", "VES"] or filter["currency_source"] == "ambiguous"
  end

  defp ambiguous_price_filter?(_filter), do: false

  defp price_matches?(%Decimal{} = price, %{"operator" => "lt"} = filter),
    do: decimal_compare(price, filter["amount"], [:lt])

  defp price_matches?(%Decimal{} = price, %{"operator" => "lte"} = filter),
    do: decimal_compare(price, filter["amount"], [:lt, :eq])

  defp price_matches?(%Decimal{} = price, %{"operator" => "gt"} = filter),
    do: decimal_compare(price, filter["amount"], [:gt])

  defp price_matches?(%Decimal{} = price, %{"operator" => "gte"} = filter),
    do: decimal_compare(price, filter["amount"], [:gt, :eq])

  defp price_matches?(%Decimal{} = price, %{"operator" => "eq"} = filter),
    do: decimal_compare(price, filter["amount"], [:eq])

  defp price_matches?(%Decimal{} = price, %{"operator" => "between"} = filter) do
    case {parse_decimal(filter["amount"]), parse_decimal(filter["amount_max"])} do
      {%Decimal{} = min, %Decimal{} = max} ->
        Decimal.compare(price, min) in [:gt, :eq] and Decimal.compare(price, max) in [:lt, :eq]

      _other ->
        false
    end
  end

  defp price_matches?(_price, _filter), do: false

  defp decimal_compare(%Decimal{} = price, amount, allowed_results) do
    case parse_decimal(amount) do
      %Decimal{} = decimal -> Decimal.compare(price, decimal) in allowed_results
      nil -> false
    end
  end

  defp comparable_price(%ProductResult{} = result, nil) do
    citation = AgenticAssistantPlatformVe.RAG.Citation.from_result(result)
    currency = citation.reference_currency || citation.currency

    if currency in ["USD", "VES"] do
      comparable_price(result, currency)
    end
  end

  defp comparable_price(%ProductResult{} = result, currency) when currency in ["USD", "VES"] do
    citation = AgenticAssistantPlatformVe.RAG.Citation.from_result(result)

    cond do
      citation.reference_currency == currency -> parse_decimal(citation.reference_price)
      citation.currency == currency -> parse_decimal(citation.price)
      true -> nil
    end
  end

  defp comparable_price(_result, _currency), do: nil

  defp parse_decimal(value) when is_binary(value) do
    value =
      value
      |> String.split(~r/\s*-\s*/, parts: 2)
      |> List.first()
      |> to_string()
      |> String.replace(~r/[^\d,.]/, "")
      |> String.replace(",", ".")

    case Decimal.parse(value) do
      {decimal, ""} -> decimal
      _other -> nil
    end
  end

  defp parse_decimal(value) when is_integer(value), do: Decimal.new(value)
  defp parse_decimal(%Decimal{} = value), do: value
  defp parse_decimal(_value), do: nil

  defp price_currency(%{"price_filter" => %{"currency" => currency}})
       when currency in ["USD", "VES"],
       do: currency

  defp price_currency(_metadata), do: nil

  defp product_available?(%ProductResult{} = result) do
    citation = AgenticAssistantPlatformVe.RAG.Citation.from_result(result)

    Enum.any?([citation.available, citation.purchasable, citation.in_stock], &(&1 == true))
  end

  defp native_evidence_status(_candidates, _filtered, %{
         "evidence_status" => "insufficient"
       }),
       do: "insufficient"

  defp native_evidence_status(candidates, filtered, metadata) do
    cond do
      candidates == [] ->
        "insufficient"

      filtered == [] ->
        "insufficient"

      needs_comparable_prices?(metadata) and comparable_price_count(filtered, metadata) < 2 ->
        "partial"

      true ->
        "sufficient"
    end
  end

  defp native_server_retrieval_status(_candidates, _filtered, %{
         "evidence_status" => "insufficient",
         "price_filter" => price_filter
       })
       when is_map(price_filter) do
    if ambiguous_price_filter?(price_filter), do: "price_ambiguous", else: "no_candidates"
  end

  defp native_server_retrieval_status(candidates, filtered, _metadata) do
    cond do
      candidates == [] -> "no_candidates"
      filtered == [] -> "no_usable_matches"
      true -> "candidates_found"
    end
  end

  defp native_limitations(_candidates, _filtered, %{"limitations" => limitations})
       when is_list(limitations),
       do: limitations

  defp native_limitations(candidates, filtered, metadata) do
    []
    |> maybe_add_limit(
      candidates == [],
      "No se encontraron productos candidatos en el catalogo conectado."
    )
    |> maybe_add_limit(
      candidates != [] and filtered == [],
      "Los productos recuperados no cumplen el filtro solicitado con evidencia comparable."
    )
    |> maybe_add_limit(
      needs_comparable_prices?(metadata) and comparable_price_count(filtered, metadata) < 2,
      "No hay al menos dos precios comparables para ordenar o comparar con seguridad."
    )
    |> Enum.reverse()
  end

  defp maybe_add_limit(limitations, true, limitation), do: [limitation | limitations]
  defp maybe_add_limit(limitations, _condition, _limitation), do: limitations

  defp needs_comparable_prices?(metadata) do
    metadata["ranking_strategy"] in ["cheapest", "most_expensive"] or
      get_in(metadata, ["price_filter", "operator"]) in @active_price_operators or
      "comparable_price" in (metadata["required_evidence"] || [])
  end

  defp comparable_price_count(results, metadata) do
    currency = price_currency(metadata)

    Enum.count(results, fn result ->
      match?(%Decimal{}, comparable_price(result, currency))
    end)
  end

  defp ranking_basis(%{"ranking_strategy" => "cheapest"}), do: "lowest_comparable_price"
  defp ranking_basis(%{"ranking_strategy" => "most_expensive"}), do: "highest_comparable_price"
  defp ranking_basis(%{"ranking_strategy" => "best_value"}), do: "availability_price_score"
  defp ranking_basis(%{"ranking_strategy" => "neutral_comparison"}), do: "neutral_catalog_order"
  defp ranking_basis(_metadata), do: "retrieval_relevance"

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
