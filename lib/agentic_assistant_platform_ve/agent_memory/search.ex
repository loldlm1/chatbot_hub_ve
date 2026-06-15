defmodule AgenticAssistantPlatformVe.AgentMemory.Search do
  @moduledoc """
  Tenant-scoped retrieval over accepted AgentMemory products.

  Search is intentionally local-only for now. AgentMemory tables do not persist
  embeddings yet, so retrieval uses Postgres full-text filters with a bounded,
  deterministic lexical fallback for cases where full-text matching is too
  strict for short multilingual memory content.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgentMemory.Conclusion
  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.Peer
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @default_limit 20
  @max_limit 100
  @fallback_scan_limit 200
  @safe_metadata_keys ~w(
    candidate_ref
    risk_category
    source
    source_observation_level
    validation_attempt_id
  )

  def search(scope, memory_session, opts_or_query \\ "", opts \\ [])

  def search(%Scope{} = scope, %MemorySession{} = memory_session, opts, [])
      when is_list(opts) do
    search(scope, memory_session, Keyword.get(opts, :query, ""), opts)
  end

  def search(%Scope{} = scope, %MemorySession{} = memory_session, query_text, opts) do
    with :ok <- ensure_memory_session(scope, memory_session),
         {:ok, filters} <- build_filters(scope, opts) do
      normalized_query = normalize_query(query_text)

      {results, fallback_used?} =
        retrieve(scope, memory_session, normalized_query, filters)

      results =
        results
        |> order_results(normalized_query)
        |> Enum.take(filters.limit)

      {:ok,
       %{
         results: results,
         metadata: %{
           query: normalized_query,
           result_count: length(results),
           retrieval_mode: :lexical,
           embedding_status: :unavailable,
           deterministic_fallback: true,
           fallback_used: fallback_used?,
           scope: %{
             tenant_id: scope.tenant_id,
             agent_memory_session_id: memory_session.id,
             observer_peer_id: filters.observer_peer_id,
             observed_peer_id: filters.observed_peer_id
           }
         }
       }}
    end
  end

  defp retrieve(scope, memory_session, "", filters) do
    {fetch_results(scope, memory_session, "", filters, false, filters.limit), false}
  end

  defp retrieve(scope, memory_session, query_text, filters) do
    results = fetch_results(scope, memory_session, query_text, filters, true, filters.limit)

    if results == [] do
      fallback_limit = max(filters.limit, filters.fallback_scan_limit)

      fallback_results =
        scope
        |> fetch_results(memory_session, query_text, filters, false, fallback_limit)
        |> Enum.filter(&(&1.score > 0))

      {fallback_results, true}
    else
      {results, false}
    end
  end

  defp fetch_results(scope, memory_session, query_text, filters, full_text?, limit) do
    []
    |> Kernel.++(
      fetch_observations(scope, memory_session, query_text, filters, full_text?, limit)
    )
    |> Kernel.++(fetch_conclusions(scope, memory_session, query_text, filters, full_text?, limit))
  end

  defp fetch_observations(scope, memory_session, query_text, filters, full_text?, limit) do
    if :observation in filters.types do
      Observation
      |> where([observation], observation.tenant_id == ^scope.tenant_id)
      |> where([observation], observation.agent_memory_session_id == ^memory_session.id)
      |> maybe_status_filter(filters.statuses)
      |> maybe_peer_filter(:observer_peer_id, filters.observer_peer_id)
      |> maybe_peer_filter(:observed_peer_id, filters.observed_peer_id)
      |> maybe_value_filter(:level, filters.observation_levels)
      |> maybe_source_range_filter(filters.source_range)
      |> maybe_text_filter(:content, query_text, full_text?)
      |> order_for_search(:content, query_text, full_text?)
      |> limit(^limit)
      |> Repo.all()
      |> Enum.map(&observation_result(&1, query_text))
    else
      []
    end
  end

  defp fetch_conclusions(scope, memory_session, query_text, filters, full_text?, limit) do
    if :conclusion in filters.types do
      Conclusion
      |> where([conclusion], conclusion.tenant_id == ^scope.tenant_id)
      |> where([conclusion], conclusion.agent_memory_session_id == ^memory_session.id)
      |> maybe_status_filter(filters.statuses)
      |> maybe_peer_filter(:observer_peer_id, filters.observer_peer_id)
      |> maybe_peer_filter(:observed_peer_id, filters.observed_peer_id)
      |> maybe_value_filter(:conclusion_type, filters.conclusion_types)
      |> maybe_source_range_filter(filters.source_range)
      |> maybe_text_filter(:content, query_text, full_text?)
      |> order_for_search(:content, query_text, full_text?)
      |> limit(^limit)
      |> Repo.all()
      |> Enum.map(&conclusion_result(&1, query_text))
    else
      []
    end
  end

  defp build_filters(scope, opts) do
    with {:ok, observer_peer_id} <-
           peer_id_filter(scope, opts, :observer_peer, :observer_peer_id),
         {:ok, observed_peer_id} <-
           peer_id_filter(scope, opts, :observed_peer, :observed_peer_id,
             aliases: [:peer, :peer_id]
           ) do
      {:ok,
       %{
         types: normalize_types(Keyword.get(opts, :types, [:observation, :conclusion])),
         statuses: normalize_values(Keyword.get(opts, :status, "accepted")),
         observer_peer_id: observer_peer_id,
         observed_peer_id: observed_peer_id,
         observation_levels:
           normalize_values(Keyword.get(opts, :observation_level, Keyword.get(opts, :level))),
         conclusion_types: normalize_values(Keyword.get(opts, :conclusion_type)),
         source_range: normalize_source_range(opts),
         limit: limit_option(opts),
         fallback_scan_limit: fallback_scan_limit(opts)
       }}
    end
  end

  defp peer_id_filter(scope, opts, struct_key, id_key, extra_opts \\ []) do
    aliases = Keyword.get(extra_opts, :aliases, [])

    case first_present(opts, [struct_key, id_key] ++ aliases) do
      nil ->
        {:ok, nil}

      %Peer{tenant_id: tenant_id, id: id} when tenant_id == scope.tenant_id and is_integer(id) ->
        {:ok, id}

      %Peer{} ->
        {:error, :not_found}

      id when is_integer(id) ->
        if owned_peer?(scope, id), do: {:ok, id}, else: {:error, :not_found}

      _other ->
        {:error, :not_found}
    end
  end

  defp first_present(opts, keys) do
    Enum.reduce_while(keys, nil, fn key, _acc ->
      value = Keyword.get(opts, key)

      if is_nil(value), do: {:cont, nil}, else: {:halt, value}
    end)
  end

  defp owned_peer?(%Scope{} = scope, id) do
    Peer
    |> where([peer], peer.tenant_id == ^scope.tenant_id)
    |> where([peer], peer.id == ^id)
    |> Repo.exists?()
  end

  defp maybe_status_filter(query, nil), do: query

  defp maybe_status_filter(query, statuses) when is_list(statuses) do
    where(query, [record], record.status in ^statuses)
  end

  defp maybe_peer_filter(query, _field, nil), do: query

  defp maybe_peer_filter(query, field, peer_id) do
    where(query, [record], field(record, ^field) == ^peer_id)
  end

  defp maybe_value_filter(query, _field, nil), do: query

  defp maybe_value_filter(query, field, values) when is_list(values) do
    where(query, [record], field(record, ^field) in ^values)
  end

  defp maybe_source_range_filter(query, nil), do: query

  defp maybe_source_range_filter(query, {start_sequence, end_sequence}) do
    query
    |> where([record], not is_nil(record.source_start_sequence))
    |> where([record], not is_nil(record.source_end_sequence))
    |> where([record], record.source_start_sequence <= ^end_sequence)
    |> where([record], record.source_end_sequence >= ^start_sequence)
  end

  defp maybe_text_filter(query, _field, "", _full_text?), do: query
  defp maybe_text_filter(query, _field, _query_text, false), do: query

  defp maybe_text_filter(query, field, query_text, true) do
    like_pattern = like_pattern(query_text)

    where(
      query,
      [record],
      fragment(
        "to_tsvector('simple', coalesce(?, '')) @@ plainto_tsquery('simple', ?)",
        field(record, ^field),
        ^query_text
      ) or ilike(field(record, ^field), ^like_pattern)
    )
  end

  defp order_for_search(query, _field, "", _full_text?), do: order_recent_first(query)
  defp order_for_search(query, _field, _query_text, false), do: order_recent_first(query)

  defp order_for_search(query, field, query_text, true) do
    order_by(
      query,
      [record],
      desc:
        fragment(
          "ts_rank_cd(to_tsvector('simple', coalesce(?, '')), plainto_tsquery('simple', ?))",
          field(record, ^field),
          ^query_text
        ),
      desc: fragment("coalesce(?, 0)", record.source_end_sequence),
      desc: record.inserted_at,
      desc: record.id
    )
  end

  defp order_recent_first(query) do
    order_by(query, [record],
      desc: fragment("coalesce(?, 0)", record.source_end_sequence),
      desc: record.inserted_at,
      desc: record.id
    )
  end

  defp observation_result(%Observation{} = observation, query_text) do
    %{
      type: :observation,
      id: observation.id,
      content: observation.content,
      score: lexical_score(observation.content, query_text),
      status: observation.status,
      level: observation.level,
      confidence: observation.confidence,
      privacy_class: observation.privacy_class,
      perspective: %{
        observer_peer_id: observation.observer_peer_id,
        observed_peer_id: observation.observed_peer_id
      },
      source: %{
        start_sequence: observation.source_start_sequence,
        end_sequence: observation.source_end_sequence,
        message_ids: observation.source_message_ids,
        event_ids: observation.source_event_ids,
        observation_ids: []
      },
      metadata: safe_metadata(observation.metadata)
    }
  end

  defp conclusion_result(%Conclusion{} = conclusion, query_text) do
    %{
      type: :conclusion,
      id: conclusion.id,
      content: conclusion.content,
      score: lexical_score(conclusion.content, query_text),
      status: conclusion.status,
      conclusion_type: conclusion.conclusion_type,
      confidence: conclusion.confidence,
      privacy_class: conclusion.privacy_class,
      perspective: %{
        observer_peer_id: conclusion.observer_peer_id,
        observed_peer_id: conclusion.observed_peer_id
      },
      source: %{
        start_sequence: conclusion.source_start_sequence,
        end_sequence: conclusion.source_end_sequence,
        message_ids: conclusion.source_message_ids,
        event_ids: conclusion.source_event_ids,
        observation_ids: conclusion.source_observation_ids
      },
      metadata: safe_metadata(conclusion.metadata)
    }
  end

  defp order_results(results, "") do
    Enum.sort_by(results, &{source_end_sequence(&1), &1.id}, :desc)
  end

  defp order_results(results, _query_text) do
    Enum.sort_by(results, &{&1.score, source_end_sequence(&1), &1.id}, :desc)
  end

  defp source_end_sequence(result), do: get_in(result, [:source, :end_sequence]) || 0

  defp normalize_types(types) do
    types
    |> List.wrap()
    |> Enum.map(&normalize_type/1)
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> [:observation, :conclusion]
      values -> Enum.uniq(values)
    end
  end

  defp normalize_type(:observation), do: :observation
  defp normalize_type(:observations), do: :observation
  defp normalize_type("observation"), do: :observation
  defp normalize_type("observations"), do: :observation
  defp normalize_type(:conclusion), do: :conclusion
  defp normalize_type(:conclusions), do: :conclusion
  defp normalize_type("conclusion"), do: :conclusion
  defp normalize_type("conclusions"), do: :conclusion
  defp normalize_type(_type), do: nil

  defp normalize_values(nil), do: nil

  defp normalize_values(values) do
    values
    |> List.wrap()
    |> Enum.map(&to_string/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> case do
      [] -> nil
      normalized -> normalized
    end
  end

  defp normalize_source_range(opts) do
    case Keyword.get(opts, :source_range) do
      {start_sequence, end_sequence}
      when is_integer(start_sequence) and is_integer(end_sequence) and start_sequence > 0 and
             end_sequence >= start_sequence ->
        {start_sequence, end_sequence}

      _other ->
        normalize_source_range(
          Keyword.get(opts, :source_start_sequence),
          Keyword.get(opts, :source_end_sequence)
        )
    end
  end

  defp normalize_source_range(start_sequence, end_sequence)
       when is_integer(start_sequence) and is_integer(end_sequence) and start_sequence > 0 and
              end_sequence >= start_sequence,
       do: {start_sequence, end_sequence}

  defp normalize_source_range(start_sequence, nil)
       when is_integer(start_sequence) and
              start_sequence > 0,
       do: {start_sequence, 2_147_483_647}

  defp normalize_source_range(nil, end_sequence)
       when is_integer(end_sequence) and
              end_sequence > 0,
       do: {1, end_sequence}

  defp normalize_source_range(_start_sequence, _end_sequence), do: nil

  defp normalize_query(query_text) when is_binary(query_text) do
    query_text
    |> String.trim()
    |> String.slice(0, 500)
  end

  defp normalize_query(_query_text), do: ""

  defp like_pattern(query_text) do
    query_text
    |> String.replace("%", "")
    |> String.replace("_", "")
    |> then(&"%#{&1}%")
  end

  defp lexical_score(_content, ""), do: 0.0

  defp lexical_score(content, query_text) when is_binary(content) do
    normalized_content = normalize_text(content)
    normalized_query = normalize_text(query_text)
    terms = query_terms(normalized_query)

    term_score =
      terms
      |> Enum.count(&String.contains?(normalized_content, &1))
      |> Kernel./(max(length(terms), 1))

    phrase_bonus = if String.contains?(normalized_content, normalized_query), do: 1.0, else: 0.0

    Float.round(term_score + phrase_bonus, 4)
  end

  defp lexical_score(_content, _query_text), do: 0.0

  defp query_terms(query_text) do
    query_text
    |> String.split(~r/[^[:alnum:]]+/u, trim: true)
    |> Enum.filter(&(String.length(&1) >= 2))
    |> Enum.uniq()
  end

  defp normalize_text(value) do
    value
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
    |> String.downcase()
  end

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      key = to_string(key)

      if key in @safe_metadata_keys do
        Map.put(acc, key, value)
      else
        acc
      end
    end)
  end

  defp safe_metadata(_metadata), do: %{}

  defp ensure_memory_session(%Scope{} = scope, %MemorySession{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp limit_option(opts) do
    opts
    |> Keyword.get(:limit, @default_limit)
    |> positive_integer(@default_limit, @max_limit)
  end

  defp fallback_scan_limit(opts) do
    opts
    |> Keyword.get(:fallback_scan_limit, @fallback_scan_limit)
    |> positive_integer(@fallback_scan_limit, @fallback_scan_limit)
  end

  defp positive_integer(value, _default, max_value)
       when is_integer(value) and value > 0 and value <= max_value,
       do: value

  defp positive_integer(_value, default, _max_value), do: default
end
