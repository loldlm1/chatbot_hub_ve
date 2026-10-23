defmodule AgenticAssistantPlatformVe.AgentMemory.Validator do
  @moduledoc """
  Deterministic guardrails for candidate AgentMemory products.

  This validator checks provenance, tenant/session ownership, field limits,
  retention/privacy classes, and obvious unsafe content before any candidate can
  be semantically validated or promoted into memory products.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @content_max_length 1_000
  @privacy_class "derived"
  @rolling_retention_policy "rolling_30d"
  @durable_retention_policy "durable_memory"

  @category_specs %{
    "observations" => %{
      product_type: "observation",
      level: "explicit",
      risk_category: "current_intent"
    },
    "assistant_commitments" => %{
      product_type: "observation",
      level: "commitment",
      risk_category: "commitment"
    },
    "negative_findings" => %{
      product_type: "observation",
      level: "negative_finding",
      risk_category: "negative_finding"
    },
    "candidate_conclusions" => %{
      product_type: "conclusion",
      risk_category: "current_intent"
    },
    "peer_card_entries" => %{
      product_type: "peer_card",
      risk_category: "durable_preference"
    },
    "contradictions" => %{
      product_type: "observation",
      level: "contradiction",
      risk_category: "contradiction"
    }
  }

  def validate_output(%Scope{} = scope, %MemorySession{} = memory_session, %{} = output) do
    with :ok <- ensure_memory_session(scope, memory_session),
         {:ok, parsed} <- parse_output(output) do
      source_context = source_context(scope, memory_session, parsed)

      parsed
      |> flatten_candidates()
      |> Enum.reduce(%{accepted: [], rejected: []}, fn candidate, acc ->
        case validate_candidate(candidate, source_context) do
          {:ok, accepted} ->
            %{acc | accepted: [accepted | acc.accepted]}

          {:error, rejected} ->
            %{acc | rejected: [rejected | acc.rejected]}
        end
      end)
      |> then(fn result ->
        {:ok,
         %{
           accepted: Enum.reverse(result.accepted),
           rejected: Enum.reverse(result.rejected)
         }}
      end)
    end
  end

  def safe_rejection(%{} = candidate, reason) do
    %{
      "candidate_ref" => candidate["candidate_ref"],
      "category" => candidate["category"],
      "product_type" => candidate["product_type"],
      "risk_category" => candidate["risk_category"],
      "reason" => reason,
      "content_sha256" => content_sha256(candidate["content"]),
      "source_event_ids" => List.wrap(candidate["source_event_ids"]),
      "source_message_ids" => List.wrap(candidate["source_message_ids"])
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  defp parse_output(output) do
    output
    |> Map.take(MemoryDerivationContract.root_keys())
    |> MemoryDerivationContract.parse()
  end

  defp flatten_candidates(parsed) do
    @category_specs
    |> Enum.flat_map(fn {category, spec} ->
      parsed
      |> Map.get(category, [])
      |> Enum.with_index()
      |> Enum.map(fn {item, index} ->
        item
        |> Map.merge(stringify_spec(spec))
        |> Map.put("category", category)
        |> Map.put("candidate_ref", "#{category}:#{index}")
        |> maybe_put_conclusion_type(item)
        |> maybe_put_entry_type(item)
      end)
    end)
  end

  defp validate_candidate(candidate, source_context) do
    with {:ok, candidate} <- validate_content(candidate),
         {:ok, candidate} <- validate_sources(candidate, source_context),
         {:ok, candidate} <- validate_memory_classes(candidate) do
      {:ok, candidate}
    else
      {:error, reason} -> {:error, safe_rejection(candidate, reason)}
    end
  end

  defp validate_content(%{"content" => content} = candidate) when is_binary(content) do
    content = String.trim(content)

    cond do
      content == "" ->
        {:error, "blank_content"}

      String.downcase(content) == "none" ->
        {:error, "literal_none"}

      String.length(content) > @content_max_length ->
        {:error, "content_too_large"}

      true ->
        {redacted, _metadata} = Redactor.redact(content)
        {:ok, Map.put(candidate, "content", redacted)}
    end
  end

  defp validate_content(_candidate), do: {:error, "blank_content"}

  defp validate_sources(candidate, source_context) do
    source_event_ids = candidate |> Map.get("source_event_ids", []) |> List.wrap() |> Enum.uniq()

    source_message_ids =
      candidate |> Map.get("source_message_ids", []) |> List.wrap() |> Enum.uniq()

    cited_by_this_candidate =
      Enum.flat_map(source_event_ids, fn id ->
        case source_context.events_by_id[id] do
          nil -> []
          event -> event.source_message_ids
        end
      end)

    cond do
      source_event_ids == [] or source_message_ids == [] ->
        {:error, "missing_source_references"}

      not Enum.all?(source_event_ids, &MapSet.member?(source_context.event_ids, &1)) ->
        {:error, "invalid_source_event"}

      not Enum.all?(source_message_ids, &MapSet.member?(source_context.message_ids, &1)) ->
        {:error, "invalid_source_message"}

      not Enum.all?(source_message_ids, &(&1 in cited_by_this_candidate)) ->
        {:error, "source_message_not_cited_by_event"}

      true ->
        source_events = Enum.map(source_event_ids, &Map.fetch!(source_context.events_by_id, &1))

        {:ok,
         candidate
         |> Map.put("source_event_ids", source_event_ids)
         |> Map.put("source_message_ids", source_message_ids)
         |> Map.put("source_start_sequence", source_start_sequence(candidate, source_events))
         |> Map.put("source_end_sequence", source_end_sequence(candidate, source_events))
         |> Map.put("source_event_id", List.first(source_event_ids))}
    end
  end

  defp validate_memory_classes(candidate) do
    retention_policy = retention_policy(candidate)

    if retention_policy in [@rolling_retention_policy, @durable_retention_policy] do
      {:ok,
       candidate
       |> Map.put("privacy_class", @privacy_class)
       |> Map.put("retention_policy", retention_policy)
       |> Map.put("expires_at", expires_at(retention_policy))}
    else
      {:error, "invalid_retention_policy"}
    end
  end

  defp source_context(%Scope{} = scope, %MemorySession{} = memory_session, parsed) do
    source_event_ids =
      parsed
      |> flatten_candidates()
      |> Enum.flat_map(&List.wrap(&1["source_event_ids"]))
      |> Enum.uniq()

    events =
      Event
      |> where([event], event.tenant_id == ^scope.tenant_id)
      |> where([event], event.agent_memory_session_id == ^memory_session.id)
      |> where([event], event.chat_session_id == ^memory_session.chat_session_id)
      |> where([event], event.expires_at > ^DateTime.utc_now(:second))
      |> where([event], event.id in ^source_event_ids)
      |> Repo.all()

    event_ids = events |> Enum.map(& &1.id) |> MapSet.new()

    cited_message_ids =
      events
      |> Enum.flat_map(&List.wrap(&1.source_message_ids))
      |> MapSet.new()

    cited_message_id_list = MapSet.to_list(cited_message_ids)

    messages =
      Message
      |> where([message], message.tenant_id == ^scope.tenant_id)
      |> where([message], message.chat_session_id == ^memory_session.chat_session_id)
      |> where([message], message.id in ^cited_message_id_list)
      |> where([message], message.retention_until > ^DateTime.utc_now(:second))
      |> Repo.all()

    %{
      events_by_id: Map.new(events, &{&1.id, &1}),
      event_ids: event_ids,
      message_ids: messages |> Enum.map(& &1.id) |> MapSet.new(),
      cited_message_ids: cited_message_ids
    }
  end

  defp ensure_memory_session(%Scope{} = scope, %MemorySession{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp source_start_sequence(candidate, source_events) do
    candidate["source_start_sequence"] || min_event_sequence(source_events)
  end

  defp source_end_sequence(candidate, source_events) do
    candidate["source_end_sequence"] || max_event_sequence(source_events)
  end

  defp min_event_sequence(source_events) do
    source_events
    |> Enum.map(& &1.source_start_sequence)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  defp max_event_sequence(source_events) do
    source_events
    |> Enum.map(& &1.source_end_sequence)
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> nil end)
  end

  defp retention_policy(%{"product_type" => "peer_card"}), do: @durable_retention_policy
  defp retention_policy(_candidate), do: @rolling_retention_policy

  defp expires_at(@rolling_retention_policy),
    do: DateTime.add(DateTime.utc_now(:second), 30, :day)

  defp expires_at(@durable_retention_policy), do: nil

  defp maybe_put_conclusion_type(candidate, %{"conclusion_type" => conclusion_type}),
    do: Map.put(candidate, "conclusion_type", conclusion_type)

  defp maybe_put_conclusion_type(candidate, _item), do: candidate

  defp maybe_put_entry_type(candidate, %{"entry_type" => entry_type}),
    do: Map.put(candidate, "entry_type", entry_type)

  defp maybe_put_entry_type(candidate, _item), do: candidate

  defp stringify_spec(spec) do
    Map.new(spec, fn {key, value} -> {Atom.to_string(key), value} end)
  end

  defp content_sha256(content) when is_binary(content) do
    :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
  end

  defp content_sha256(_content), do: nil
end
