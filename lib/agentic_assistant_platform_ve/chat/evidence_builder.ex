defmodule AgenticAssistantPlatformVe.Chat.EvidenceBuilder do
  alias AgenticAssistantPlatformVe.LLM.ToolPlanExecutor
  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @max_products 5
  @default_minimum_sufficient_score 0.35
  @description_excerpt_chars 220

  def build(%Scope{} = scope, base_context, decision, opts \\ []) when is_map(decision) do
    with {:ok, tool_result} <-
           ToolPlanExecutor.execute(
             scope,
             base_context,
             Map.get(decision, :tool_plan, []),
             opts
           ) do
      context = tool_result.grounding_context || base_context
      {context, tools_evidence} = apply_decision(context, decision, tool_result)

      {:ok,
       %{
         attempts: [],
         tool_messages: [],
         grounding_context: context,
         tools_evidence: tools_evidence,
         tool_results: tool_result.tool_results,
         tool_names: tool_result.tool_names,
         tool_result_count: tool_result.tool_result_count,
         failed_tool_count: tool_result.failed_tool_count,
         candidate_count: tool_result.candidate_count
       }}
    end
  end

  defp apply_decision(%RAGContext{} = context, decision, tool_result) do
    candidates = context.results || []
    ranked = candidates |> apply_price_filter(decision) |> apply_ranking(decision)

    filtered_context =
      context.query
      |> RAGContext.from_results(ranked,
        retrieval_mode: context.retrieval_mode,
        live_facts_status: context.live_facts_status,
        metadata:
          Map.merge(context.metadata || %{}, %{
            "evidence_status" => evidence_status(candidates, ranked, decision, tool_result),
            "server_retrieval_status" =>
              server_retrieval_status(candidates, ranked, decision, tool_result),
            "planner_completion_mode" => decision.completion_mode,
            "planner_catalog_intent" => decision.catalog_intent,
            "planner_ranking_strategy" => Map.get(decision, :ranking_strategy)
          })
      )
      |> RAGContext.with_trace(context.trace_public_id)

    {filtered_context, evidence_map(context, filtered_context, decision, tool_result)}
  end

  defp apply_decision(_context, decision, tool_result) do
    evidence = %{
      "evidence_status" => "insufficient",
      "server_retrieval_status" => server_retrieval_status([], [], decision, tool_result),
      "candidate_count" => 0,
      "matched_count" => 0,
      "filtered_count" => 0,
      "tool_names" => tool_result.tool_names,
      "failed_tool_count" => tool_result.failed_tool_count,
      "catalog_intent" => decision.catalog_intent,
      "completion_mode" => decision.completion_mode,
      "limitations" => ["No se recupero contexto de catalogo para este turno."]
    }

    {nil, evidence}
  end

  defp apply_price_filter(results, %{price_filter: price_filter})
       when is_map(price_filter) and map_size(price_filter) > 0 do
    case price_currency(price_filter) do
      nil ->
        []

      currency ->
        Enum.filter(results, fn result ->
          case comparable_price(result, currency) do
            %Decimal{} = price -> price_matches?(price, price_filter)
            nil -> false
          end
        end)
    end
  end

  defp apply_price_filter(results, _decision), do: results

  defp apply_ranking(results, %{ranking_strategy: "cheapest"} = decision),
    do: sort_by_price(results, price_currency(Map.get(decision, :price_filter)), :asc)

  defp apply_ranking(results, %{ranking_strategy: "most_expensive"} = decision),
    do: sort_by_price(results, price_currency(Map.get(decision, :price_filter)), :desc)

  defp apply_ranking(results, %{ranking_strategy: "best_value"} = decision) do
    currency = price_currency(Map.get(decision, :price_filter))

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

  defp apply_ranking(results, _decision), do: results

  defp sort_by_price(results, nil, _direction), do: results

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

  defp price_matches?(%Decimal{} = price, %{"operator" => "lt", "amount" => amount}),
    do: Decimal.compare(price, Decimal.new(amount)) == :lt

  defp price_matches?(%Decimal{} = price, %{"operator" => "lte", "amount" => amount}),
    do: Decimal.compare(price, Decimal.new(amount)) in [:lt, :eq]

  defp price_matches?(%Decimal{} = price, %{"operator" => "gt", "amount" => amount}),
    do: Decimal.compare(price, Decimal.new(amount)) == :gt

  defp price_matches?(%Decimal{} = price, %{"operator" => "gte", "amount" => amount}),
    do: Decimal.compare(price, Decimal.new(amount)) in [:gt, :eq]

  defp price_matches?(%Decimal{} = price, %{"operator" => "eq", "amount" => amount}),
    do: Decimal.compare(price, Decimal.new(amount)) == :eq

  defp price_matches?(%Decimal{} = price, %{
         "operator" => "between",
         "amount" => amount,
         "amount_max" => amount_max
       }) do
    Decimal.compare(price, Decimal.new(amount)) in [:gt, :eq] and
      Decimal.compare(price, Decimal.new(amount_max)) in [:lt, :eq]
  end

  defp price_matches?(_price, _filter), do: false

  defp evidence_map(%RAGContext{} = original, %RAGContext{} = filtered, decision, tool_result) do
    original_results = original.results
    filtered_results = filtered.results

    status =
      evidence_status(original_results, filtered_results, decision, tool_result)

    %{
      "evidence_status" => status,
      "server_retrieval_status" =>
        server_retrieval_status(original_results, filtered_results, decision, tool_result),
      "completion_mode" => decision.completion_mode,
      "catalog_intent" => decision.catalog_intent,
      "normalized_query" => decision.normalized_query,
      "candidate_count" => length(original_results),
      "matched_count" => length(filtered_results),
      "filtered_count" => max(length(original_results) - length(filtered_results), 0),
      "tool_names" => tool_result.tool_names,
      "tool_result_count" => tool_result.tool_result_count,
      "failed_tool_count" => tool_result.failed_tool_count,
      "required_evidence" => Map.get(decision, :required_evidence, []),
      "ranking_strategy" => Map.get(decision, :ranking_strategy),
      "ranking_basis" => ranking_basis(decision),
      "price_filter" => Map.get(decision, :price_filter, %{}),
      "price_basis" => price_basis(decision),
      "currency_source" => currency_source(decision),
      "ambiguity_status" => ambiguity_status(decision),
      "limitations" => limitations(status, decision, original, filtered, tool_result),
      "products" => safe_products(filtered)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp evidence_status(candidates, matched, decision, tool_result) do
    cond do
      ambiguous_currency?(decision) ->
        "insufficient"

      matched == [] ->
        "insufficient"

      weak_product_match?(matched, decision) ->
        "partial"

      requires_comparable_prices?(decision) and comparable_price_count(matched, decision) < 2 ->
        "partial"

      (tool_result.failed_tool_count || 0) > 0 ->
        "partial"

      candidates == [] ->
        "insufficient"

      true ->
        "sufficient"
    end
  end

  defp server_retrieval_status(candidates, matched, decision, tool_result) do
    cond do
      ambiguous_currency?(decision) ->
        "price_ambiguous"

      candidates == [] and (tool_result.failed_tool_count || 0) > 0 ->
        "tool_failure"

      candidates == [] ->
        "no_candidates"

      matched == [] ->
        "no_usable_matches"

      true ->
        "candidates_found"
    end
  end

  defp limitations("sufficient", _decision, _original, _filtered, _tool_result), do: []

  defp limitations(_status, decision, original, filtered, tool_result) do
    original_results = original.results || []
    filtered_results = filtered.results || []

    []
    |> maybe_add_limit(
      ambiguous_currency?(decision),
      "Falta moneda explicita para comparar precios."
    )
    |> maybe_add_limit(
      original_results == [],
      "No se encontraron productos candidatos en el catalogo conectado."
    )
    |> maybe_add_limit(
      original_results != [] and filtered_results == [],
      "Los productos recuperados no cumplen el filtro solicitado con evidencia comparable."
    )
    |> maybe_add_limit(
      filtered_results != [] and weak_product_match?(filtered_results, decision),
      "Los productos recuperados tienen baja coincidencia con la solicitud."
    )
    |> maybe_add_limit(
      requires_comparable_prices?(decision) and
        comparable_price_count(filtered.results || [], decision) < 2,
      "No hay al menos dos precios comparables para ordenar o comparar con seguridad."
    )
    |> maybe_add_limit(
      (tool_result.failed_tool_count || 0) > 0,
      "Una herramienta no devolvio evidencia completa."
    )
    |> Enum.reverse()
  end

  defp maybe_add_limit(limitations, true, limitation), do: [limitation | limitations]
  defp maybe_add_limit(limitations, _condition, _limitation), do: limitations

  defp safe_products(%RAGContext{} = context) do
    context.results
    |> Enum.zip(context.citations)
    |> Enum.take(@max_products)
    |> Enum.map(fn {%ProductResult{} = result, citation} ->
      currency = price_currency(%{"currency" => citation.reference_currency || citation.currency})

      %{
        "title" => safe_string(citation.title, 140),
        "description_excerpt" =>
          safe_string(citation.description_excerpt, @description_excerpt_chars),
        "external_id" => citation.external_id,
        "sku" => citation.sku,
        "currency" => citation.currency,
        "price" => citation.price,
        "price_ves" => citation.price_ves,
        "price_usd" => citation.price_usd,
        "reference_currency" => citation.reference_currency,
        "reference_price" => citation.reference_price,
        "in_stock" => citation.in_stock,
        "available" => citation.available,
        "purchasable" => citation.purchasable,
        "facts_source" => citation.facts_source,
        "comparable_price" => result |> comparable_price(currency) |> maybe_decimal_to_string(),
        "comparable_currency" => currency,
        "match_signals" => match_signals(result),
        "score" => Float.round(result.score, 4)
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
      |> Map.new()
    end)
  end

  defp match_signals(%ProductResult{} = result) do
    %{
      "score" => Float.round(result.score, 4),
      "retrieval_mode" => result.retrieval_mode,
      "score_band" => score_band(result.score)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp score_band(score) when is_number(score) do
    cond do
      score < minimum_sufficient_score() -> "weak"
      score < 0.7 -> "candidate"
      true -> "strong"
    end
  end

  defp score_band(_score), do: nil

  defp comparable_price_count(results, decision) do
    currency = price_currency(Map.get(decision, :price_filter))

    results
    |> Enum.count(fn result -> match?(%Decimal{}, comparable_price(result, currency)) end)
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
      citation.reference_currency == currency ->
        parse_decimal(citation.reference_price)

      citation.currency == currency ->
        parse_decimal(citation.price)

      true ->
        nil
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
  defp parse_decimal(_value), do: nil

  defp maybe_decimal_to_string(%Decimal{} = decimal), do: Decimal.to_string(decimal, :normal)
  defp maybe_decimal_to_string(_decimal), do: nil

  defp safe_string(nil, _max), do: nil

  defp safe_string(value, max) do
    value
    |> to_string()
    |> String.replace(~r/[\r\n\t]+/, " ")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
    |> String.slice(0, max)
  end

  defp price_currency(nil), do: nil
  defp price_currency(%{"currency" => currency}) when currency in ["USD", "VES"], do: currency
  defp price_currency(%{currency: currency}) when currency in ["USD", "VES"], do: currency
  defp price_currency(_filter), do: nil

  defp product_available?(%ProductResult{} = result) do
    citation = AgenticAssistantPlatformVe.RAG.Citation.from_result(result)

    Enum.any?([citation.available, citation.purchasable, citation.in_stock], &(&1 == true))
  end

  defp ambiguous_currency?(%{price_filter: %{} = filter}) when map_size(filter) > 0 do
    Map.get(filter, "currency_source") in ["ambiguous", "none"] or
      Map.get(filter, "currency") not in ["USD", "VES"]
  end

  defp ambiguous_currency?(_decision), do: false

  defp requires_comparable_prices?(decision) do
    decision.catalog_intent in ["product_comparison", "price_filter"] or
      Map.get(decision, :ranking_strategy) in ["cheapest", "most_expensive"] or
      "comparable_price" in Map.get(decision, :required_evidence, []) or
      "price" in Map.get(decision, :required_evidence, [])
  end

  defp weak_product_match?(results, decision) when is_list(results) do
    requires_product_match?(decision) and
      Enum.all?(results, fn
        %ProductResult{score: score} when is_number(score) ->
          score < minimum_sufficient_score()

        _result ->
          false
      end)
  end

  defp requires_product_match?(decision) do
    decision.catalog_intent in [
      "product_discovery",
      "product_recommendation",
      "product_comparison",
      "price_filter",
      "availability_check",
      "follow_up"
    ] or "product_match" in Map.get(decision, :required_evidence, [])
  end

  defp minimum_sufficient_score do
    :agentic_assistant_platform_ve
    |> Application.get_env(:rag, [])
    |> Keyword.get(:minimum_sufficient_evidence_score, @default_minimum_sufficient_score)
  end

  defp ranking_basis(%{ranking_strategy: "cheapest"}), do: "lowest_comparable_price"
  defp ranking_basis(%{ranking_strategy: "most_expensive"}), do: "highest_comparable_price"
  defp ranking_basis(%{ranking_strategy: "best_value"}), do: "availability_price_score"
  defp ranking_basis(%{ranking_strategy: "neutral_comparison"}), do: "neutral_catalog_order"
  defp ranking_basis(_decision), do: "retrieval_relevance"

  defp price_basis(%{price_filter: %{} = filter}) when map_size(filter) > 0 do
    "#{filter["operator"]}:#{filter["currency"] || "unknown"}"
  end

  defp price_basis(_decision), do: "not_requested"

  defp currency_source(%{price_filter: %{} = filter}), do: filter["currency_source"]
  defp currency_source(_decision), do: nil

  defp ambiguity_status(decision) do
    if ambiguous_currency?(decision), do: "currency_required", else: "resolved"
  end
end
