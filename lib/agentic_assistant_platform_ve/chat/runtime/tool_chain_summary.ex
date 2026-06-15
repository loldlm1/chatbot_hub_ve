defmodule AgenticAssistantPlatformVe.Chat.Runtime.ToolChainSummary do
  @moduledoc """
  Builds a bounded, deterministic summary of server-executed tool work.

  The summary is prompt/audit context, not a source of product facts. Product
  facts remain in the catalog evidence contract.
  """

  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext

  @max_tools 8
  @max_queries 6
  @max_limitations 6
  @max_required_evidence 6
  @stop_words ~w(
    a al algo algun alguna algunas algunos ante bajo cabe con contra cual cuales cuando de del
    desde donde dos el ella ellas ellos en entre era es esta estan estar este esto estos hacia
    hasta hay la las lo los mas mi mis mucha muchas mucho muchos necesito para por que quiero se
    sea ser si sin sobre su sus un una unas unos y ya
  )

  def build(opts) when is_map(opts) do
    context = Map.get(opts, :grounding_context) || Map.get(opts, "grounding_context")
    evidence = Map.get(opts, :tools_evidence) || Map.get(opts, "tools_evidence") || %{}
    tool_results = Map.get(opts, :tool_results) || Map.get(opts, "tool_results") || []
    tool_names = Map.get(opts, :tool_names) || Map.get(opts, "tool_names") || []

    metadata = metadata(context)
    raw_queries = tool_queries(tool_results)
    query_history = query_history(raw_queries)

    %{
      "rounds" => nonnegative_integer(Map.get(opts, :native_rounds) || Map.get(opts, "rounds")),
      "tools_called" => normalized_tool_names(tool_names, tool_results, evidence),
      "queries" => Enum.map(query_history, & &1["query"]),
      "query_history" => query_history,
      "latest_query_change" => latest_query_change(raw_queries),
      "evidence_status" =>
        first_present([evidence["evidence_status"], metadata["evidence_status"]]),
      "server_retrieval_status" =>
        first_present([
          evidence["server_retrieval_status"],
          metadata["server_retrieval_status"]
        ]),
      "candidate_count" =>
        first_present([evidence["candidate_count"], metadata["candidate_count"]]),
      "matched_count" => first_present([evidence["matched_count"], metadata["matched_count"]]),
      "filtered_count" => first_present([evidence["filtered_count"], metadata["filtered_count"]]),
      "retrieved_candidate_count" =>
        first_present([
          evidence["retrieved_candidate_count"],
          metadata["retrieved_candidate_count"],
          evidence["candidate_count"],
          metadata["candidate_count"]
        ]),
      "usable_match_count" =>
        first_present([
          evidence["usable_match_count"],
          metadata["usable_match_count"],
          evidence["matched_count"],
          metadata["matched_count"]
        ]),
      "filtered_out_count" =>
        first_present([
          evidence["filtered_out_count"],
          metadata["filtered_out_count"],
          evidence["filtered_count"],
          metadata["filtered_count"]
        ]),
      "tool_result_count" =>
        first_present([evidence["tool_result_count"], metadata["tool_result_count"]]),
      "failed_tool_count" =>
        first_present([evidence["failed_tool_count"], metadata["failed_tool_count"]]),
      "ranking_strategy" =>
        first_present([evidence["ranking_strategy"], metadata["ranking_strategy"]]),
      "ranking_basis" => first_present([evidence["ranking_basis"], metadata["ranking_basis"]]),
      "price_filter" => first_present([evidence["price_filter"], metadata["price_filter"]]),
      "required_evidence" =>
        limited_list(
          first_present([evidence["required_evidence"], metadata["required_evidence"]]),
          @max_required_evidence
        ),
      "limitations" =>
        limited_list(
          first_present([evidence["limitations"], metadata["limitations"]]),
          @max_limitations
        )
    }
    |> Enum.reject(fn {_key, value} -> empty?(value) end)
    |> Map.new()
  end

  def build(_opts), do: %{}

  def duplicate_query?(query, previous_queries) do
    normalized = normalize_query(query)

    normalized != "" and
      previous_queries
      |> List.wrap()
      |> Enum.any?(&(normalize_query(&1) == normalized))
  end

  def materially_different_query?(query, previous_queries) do
    case query_change(query, previous_queries) do
      %{"status" => "material"} -> true
      _change -> false
    end
  end

  def query_change(query, previous_queries) do
    normalized = normalize_query(query)
    previous_queries = previous_queries |> List.wrap() |> Enum.filter(&is_binary/1)

    cond do
      normalized == "" ->
        %{"status" => "empty", "normalized_query" => ""}

      duplicate_query?(query, previous_queries) ->
        %{"status" => "duplicate", "normalized_query" => normalized}

      previous_queries == [] ->
        %{"status" => "material", "normalized_query" => normalized}

      true ->
        previous = List.last(previous_queries)
        current_terms = material_terms(query)
        previous_terms = material_terms(previous)
        added = MapSet.difference(current_terms, previous_terms) |> sorted_terms()
        removed = MapSet.difference(previous_terms, current_terms) |> sorted_terms()

        %{
          "status" => if(added == [] and removed == [], do: "not_material", else: "material"),
          "normalized_query" => normalized,
          "compared_to" => normalize_query(previous),
          "added_terms" => added,
          "removed_terms" => removed
        }
        |> Enum.reject(fn {_key, value} -> empty?(value) end)
        |> Map.new()
    end
  end

  def normalize_query(query) when is_binary(query) do
    query
    |> String.downcase()
    |> strip_accents()
    |> String.replace(~r/[^\p{L}\p{N}\s]+/u, " ")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  def normalize_query(_query), do: ""

  defp metadata(%RAGContext{metadata: metadata}) when is_map(metadata), do: metadata
  defp metadata(_context), do: %{}

  defp normalized_tool_names(tool_names, tool_results, evidence) do
    candidates =
      tool_names
      |> List.wrap()
      |> Kernel.++(List.wrap(evidence["tool_names"]))
      |> Kernel.++(Enum.map(List.wrap(tool_results), &tool_name/1))

    candidates
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.slice(&1, 0, 80))
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(@max_tools)
  end

  defp tool_name(%{"tool" => tool}), do: tool
  defp tool_name(%{tool: tool}), do: tool
  defp tool_name(_tool_result), do: nil

  defp tool_queries(tool_results) do
    tool_results
    |> List.wrap()
    |> Enum.flat_map(fn result ->
      case tool_query(result) do
        query when is_binary(query) -> [query]
        _query -> []
      end
    end)
  end

  defp query_history(queries) do
    queries
    |> Enum.map(&query_history_entry/1)
    |> Enum.reject(&(&1 == %{}))
    |> uniq_by_normalized_query()
    |> Enum.take(@max_queries)
  end

  defp tool_query(%{"query" => query}), do: query
  defp tool_query(%{query: query}), do: query
  defp tool_query(_result), do: nil

  defp query_history_entry(query) do
    normalized = normalize_query(query)

    %{
      "query" => query |> String.trim() |> String.slice(0, 300),
      "normalized_query" => String.slice(normalized, 0, 300)
    }
    |> Enum.reject(fn {_key, value} -> empty?(value) end)
    |> Map.new()
  end

  defp uniq_by_normalized_query(entries) do
    entries
    |> Enum.reduce({[], MapSet.new()}, fn entry, {kept, seen} ->
      normalized = entry["normalized_query"]

      if MapSet.member?(seen, normalized) do
        {kept, seen}
      else
        {kept ++ [entry], MapSet.put(seen, normalized)}
      end
    end)
    |> elem(0)
  end

  defp latest_query_change([query]), do: query_change(query, [])

  defp latest_query_change([_ | _] = queries) do
    latest = List.last(queries)
    previous = Enum.drop(queries, -1)
    query_change(latest, previous)
  end

  defp latest_query_change(_history), do: nil

  defp material_terms(query) do
    query
    |> normalize_query()
    |> String.split(" ", trim: true)
    |> Enum.reject(&(&1 in @stop_words))
    |> Enum.reject(&(String.length(&1) < 3))
    |> MapSet.new()
  end

  defp sorted_terms(%MapSet{} = terms), do: terms |> MapSet.to_list() |> Enum.sort()

  defp strip_accents(value) do
    value
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
  end

  defp limited_list(values, limit) when is_list(values) do
    values
    |> Enum.filter(&(is_binary(&1) or is_number(&1) or is_boolean(&1)))
    |> Enum.map(&safe_scalar/1)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.take(limit)
  end

  defp limited_list(_values, _limit), do: nil

  defp safe_scalar(value) when is_binary(value), do: String.slice(value, 0, 160)
  defp safe_scalar(value) when is_number(value) or is_boolean(value), do: value
  defp safe_scalar(_value), do: nil

  defp first_present(values) do
    Enum.find(values, fn value -> not empty?(value) end)
  end

  defp nonnegative_integer(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(_value), do: 0

  defp empty?(value), do: value in [nil, "", [], %{}]
end
