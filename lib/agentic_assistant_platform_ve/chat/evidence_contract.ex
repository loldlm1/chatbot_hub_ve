defmodule AgenticAssistantPlatformVe.Chat.EvidenceContract do
  @moduledoc """
  Compact model-facing evidence contract for grounded catalog answers.

  The contract is rendered as XML-native prompt context. Internal state remains
  map/JSONB friendly, while prompt manifests get readable escaped sections with
  exact product identities and evidence state.
  """

  alias AgenticAssistantPlatformVe.Chat.PromptXml
  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext

  @version 2
  @default_products 3
  @max_products 5
  @close_score_delta 0.08

  def version, do: @version

  def from_tools_evidence(%{} = evidence) do
    raw_products = Map.get(evidence, "products", [])

    products =
      raw_products
      |> normalize_products(product_limit(evidence, raw_products))

    %{
      "version" => @version,
      "source" => "server_tools",
      "evidence_status" => safe_string(evidence["evidence_status"] || "unknown", 40),
      "server_retrieval_status" =>
        safe_string(evidence["server_retrieval_status"] || "unknown", 40),
      "completion_mode" => safe_string(evidence["completion_mode"] || "unknown", 60),
      "catalog_intent" => safe_string(evidence["catalog_intent"] || "unknown", 80),
      "normalized_query" => safe_string(evidence["normalized_query"] || "", 180),
      "retrieved_candidate_count" =>
        safe_integer(evidence["retrieved_candidate_count"] || evidence["candidate_count"], 0),
      "usable_match_count" =>
        safe_integer(evidence["usable_match_count"] || evidence["matched_count"], 0),
      "filtered_out_count" =>
        safe_integer(evidence["filtered_out_count"] || evidence["filtered_count"], 0),
      "tool_result_count" => safe_integer(evidence["tool_result_count"], 0),
      "failed_tool_count" => safe_integer(evidence["failed_tool_count"], 0),
      "tool_names" => safe_string_list(evidence["tool_names"]),
      "required_evidence" => safe_string_list(evidence["required_evidence"]),
      "ranking" => %{
        "strategy" => safe_string(evidence["ranking_strategy"] || "relevance", 80),
        "basis" => safe_string(evidence["ranking_basis"] || "retrieval_relevance", 80)
      },
      "price" => %{
        "filter" => safe_map(evidence["price_filter"] || %{}),
        "basis" => safe_string(evidence["price_basis"] || "not_requested", 80),
        "currency_source" => safe_string(evidence["currency_source"] || "none", 40),
        "ambiguity_status" => safe_string(evidence["ambiguity_status"] || "resolved", 60)
      },
      "limitations" => safe_string_list(evidence["limitations"], 240),
      "allowed_product_ids" => Enum.map(products, & &1["evidence_id"]),
      "products" => products
    }
    |> compact()
  end

  def from_context(%RAGContext{} = context) do
    products =
      context.results
      |> Enum.zip(context.citations)
      |> Enum.take(@max_products)
      |> Enum.with_index(1)
      |> Enum.map(fn {{result, citation}, index} ->
        %{
          "evidence_id" => "product_#{index}",
          "title" => safe_string(citation.title, 140),
          "description_excerpt" => safe_string(citation.description_excerpt, 220),
          "store_name" => safe_string(citation.store_name, 120),
          "source_label" => safe_string(citation.source_label, 220),
          "source_store_id" => safe_string(citation.source_store_id, 160),
          "external_id" => safe_string(citation.external_id, 120),
          "sku" => safe_string(citation.sku, 120),
          "url" => safe_string(citation.url, 500),
          "currency" => safe_string(citation.currency, 12),
          "price" => safe_string(citation.price, 80),
          "price_ves" => safe_string(citation.price_ves, 80),
          "price_usd" => safe_string(citation.price_usd, 80),
          "reference_currency" => safe_string(citation.reference_currency, 12),
          "reference_price" => safe_string(citation.reference_price, 80),
          "in_stock" => safe_boolean(citation.in_stock),
          "available" => safe_boolean(citation.available),
          "purchasable" => safe_boolean(citation.purchasable),
          "facts_source" => safe_string(citation.facts_source || "catalog", 80),
          "match_signals" =>
            safe_map(%{
              "score" => safe_number(result.score),
              "retrieval_mode" => safe_string(result.retrieval_mode, 80)
            })
        }
        |> compact()
      end)

    %{
      "version" => @version,
      "source" => "grounding_context",
      "evidence_status" => safe_string(context.metadata["evidence_status"] || "unknown", 40),
      "server_retrieval_status" =>
        safe_string(context.metadata["server_retrieval_status"] || "unknown", 40),
      "retrieval_mode" => safe_string(context.retrieval_mode || "unknown", 80),
      "live_facts_status" => safe_string(context.live_facts_status || "skipped", 80),
      "trace_public_id" => safe_string(context.trace_public_id, 160),
      "retrieved_candidate_count" =>
        safe_integer(
          context.metadata["retrieved_candidate_count"] || context.metadata["candidate_count"],
          length(context.citations || [])
        ),
      "usable_match_count" =>
        safe_integer(
          context.metadata["usable_match_count"] || context.metadata["matched_count"],
          length(products)
        ),
      "filtered_out_count" =>
        safe_integer(
          context.metadata["filtered_out_count"] || context.metadata["filtered_count"],
          0
        ),
      "allowed_product_ids" => Enum.map(products, & &1["evidence_id"]),
      "products" => products
    }
    |> compact()
  end

  def render_xml(contract, opts \\ [])

  def render_xml(%{} = contract, opts) when is_list(opts) do
    character_budget = Keyword.get(opts, :character_budget)
    include_policy? = Keyword.get(opts, :include_policy?, true)

    contract
    |> fit_contract(character_budget, include_policy?)
    |> render_contract_xml(include_policy?)
  end

  def render_xml(%{} = contract, character_budget) when is_integer(character_budget) do
    render_xml(contract, character_budget: character_budget)
  end

  defp render_contract_xml(%{} = contract, include_policy?) do
    """
    #{PromptXml.render("evidencia_del_catalogo", contract, item_tags: %{"allowed_product_ids" => "product_id", "limitations" => "limitation", "products" => "product", "required_evidence" => "requirement", "tool_names" => "tool"})}
    #{evidence_policy_xml(include_policy?)}
    """
    |> String.trim()
  end

  defp evidence_policy_xml(true) do
    PromptXml.rules("politica_del_uso_de_evidencia", [
      "Usa la evidencia del catalogo como fuente unica para productos, precios, monedas, stock y disponibilidad.",
      "Si el estatus de la evidencia no es suficiente, explica la limitacion y pide el dato minimo util.",
      "Para recomendar productos, usa solo los datos presentes en la evidencia del catalogo.",
      "No inventes productos, precios, moneda, disponibilidad ni politicas.",
      "No muestres ningun dato interno de la evidencia del catalogo al cliente."
    ])
  end

  defp evidence_policy_xml(_include_policy?), do: ""

  defp fit_contract(contract, nil, _include_policy?), do: contract

  defp fit_contract(contract, character_budget, include_policy?)
       when is_integer(character_budget) and character_budget > 0 do
    cond do
      String.length(render_contract_xml(contract, include_policy?)) <= character_budget ->
        contract

      match?([_ | _], contract["products"]) ->
        products = Enum.drop(contract["products"], -1)

        contract
        |> Map.put("products", products)
        |> Map.put("allowed_product_ids", Enum.map(products, & &1["evidence_id"]))
        |> compact()
        |> fit_contract(character_budget, include_policy?)

      true ->
        contract
        |> Map.take([
          "version",
          "source",
          "evidence_status",
          "server_retrieval_status",
          "completion_mode",
          "catalog_intent",
          "retrieval_mode",
          "live_facts_status",
          "retrieved_candidate_count",
          "usable_match_count",
          "filtered_out_count",
          "failed_tool_count",
          "limitations"
        ])
        |> compact()
    end
  end

  defp fit_contract(contract, _character_budget, _include_policy?), do: contract

  defp normalize_products(products, limit) when is_list(products) do
    products
    |> Enum.filter(&is_map/1)
    |> Enum.take(limit)
    |> Enum.with_index(1)
    |> Enum.map(fn {product, index} ->
      %{
        "evidence_id" => "product_#{index}",
        "title" => safe_string(product["title"], 140),
        "description_excerpt" => safe_string(product["description_excerpt"], 220),
        "store_name" => safe_string(product["store_name"], 120),
        "source_label" => safe_string(product["source_label"], 220),
        "source_store_id" => safe_string(product["source_store_id"], 160),
        "external_id" => safe_string(product["external_id"], 120),
        "sku" => safe_string(product["sku"], 120),
        "currency" => safe_string(product["currency"], 12),
        "price" => safe_string(product["price"], 80),
        "price_ves" => safe_string(product["price_ves"], 80),
        "price_usd" => safe_string(product["price_usd"], 80),
        "reference_currency" => safe_string(product["reference_currency"], 12),
        "reference_price" => safe_string(product["reference_price"], 80),
        "comparable_currency" => safe_string(product["comparable_currency"], 12),
        "comparable_price" => safe_string(product["comparable_price"], 80),
        "match_signals" => safe_map(product["match_signals"] || %{}),
        "in_stock" => safe_boolean(product["in_stock"]),
        "available" => safe_boolean(product["available"]),
        "purchasable" => safe_boolean(product["purchasable"]),
        "facts_source" => safe_string(product["facts_source"] || "catalog", 80),
        "score" => safe_number(product["score"])
      }
      |> compact()
    end)
  end

  defp normalize_products(_products, _limit), do: []

  defp product_limit(evidence, products) do
    cond do
      comparison_context?(evidence) -> @max_products
      close_product_scores?(products) -> @max_products
      true -> @default_products
    end
  end

  defp comparison_context?(%{} = evidence) do
    ranking_strategy = safe_string(evidence["ranking_strategy"], 80)
    catalog_intent = safe_string(evidence["catalog_intent"], 80)
    ranking_basis = safe_string(evidence["ranking_basis"], 120)
    required_evidence = safe_string_list(evidence["required_evidence"])
    price_filter = safe_map(evidence["price_filter"] || %{})

    ranking_strategy in ["cheapest", "most_expensive", "best_value"] or
      catalog_intent in ["price_comparison", "product_comparison"] or
      String.contains?(ranking_basis || "", "price") or
      Enum.any?(required_evidence, &String.contains?(&1, "comparison")) or
      price_filter != %{}
  end

  defp close_product_scores?(products) when is_list(products) do
    scores =
      products
      |> Enum.filter(&is_map/1)
      |> Enum.take(@max_products)
      |> Enum.map(&product_score/1)

    case scores do
      [top | rest] when length(rest) >= @default_products ->
        Enum.any?(Enum.drop(rest, @default_products - 1), fn score ->
          is_number(score) and is_number(top) and top - score <= @close_score_delta
        end)

      _scores ->
        false
    end
  end

  defp close_product_scores?(_products), do: false

  defp product_score(product) when is_map(product) do
    product["score"] ||
      get_in(product, ["match_signals", "score"]) ||
      get_in(product, [:match_signals, "score"]) ||
      get_in(product, ["match_signals", :score]) ||
      get_in(product, [:match_signals, :score])
  end

  defp product_score(_product), do: nil

  defp safe_map(%{} = map) do
    map
    |> Enum.take(20)
    |> Map.new(fn {key, value} -> {safe_string(key, 80), safe_value(value)} end)
    |> compact()
  end

  defp safe_map(_map), do: %{}

  defp safe_value(value) when is_binary(value), do: safe_string(value, 160)
  defp safe_value(value) when is_integer(value) or is_float(value) or is_boolean(value), do: value
  defp safe_value(nil), do: nil
  defp safe_value(value) when is_map(value), do: safe_map(value)
  defp safe_value(value), do: value |> inspect() |> safe_string(160)

  defp safe_string_list(values, max_length \\ 100)

  defp safe_string_list(values, max_length) when is_list(values) do
    values
    |> Enum.map(&safe_string(&1, max_length))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
    |> Enum.take(12)
  end

  defp safe_string_list(_values, _max_length), do: []

  defp safe_string(nil, _max_length), do: nil

  defp safe_string(value, max_length) do
    value
    |> to_string()
    |> String.replace(~r/[\r\n\t]+/, " ")
    |> String.trim()
    |> String.slice(0, max_length)
  end

  defp safe_integer(value, _default) when is_integer(value) and value >= 0, do: value
  defp safe_integer(_value, default), do: default

  defp safe_boolean(value) when is_boolean(value), do: value
  defp safe_boolean(_value), do: nil

  defp safe_number(value) when is_integer(value) or is_float(value), do: value
  defp safe_number(_value), do: nil

  defp compact(map) when is_map(map) do
    map
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end
end
