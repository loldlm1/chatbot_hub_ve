defmodule AgenticAssistantPlatformVe.AgentMemory.Dreamer do
  @moduledoc """
  Delayed deterministic consolidation over accepted AgentMemory observations.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Conclusion
  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.Peer
  alias AgenticAssistantPlatformVe.AgentMemory.PeerCard
  alias AgenticAssistantPlatformVe.AgentMemory.Prompts.PeerCardDeriver
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempts
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentMemory.Telemetry, as: MemoryTelemetry
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Usage
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @schema_name "agent_memory.dream"
  @schema_version 1
  @default_max_observations 120

  def consolidate(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    started_at = System.monotonic_time(:millisecond)

    result =
      with :ok <- ensure_memory_session(scope, memory_session),
           observations when observations != [] <-
             accepted_observations(scope, memory_session, opts),
           {:ok, attempt} <- create_attempt(scope, memory_session, observations),
           {:ok, result} <- persist_consolidation(scope, memory_session, attempt, observations),
           {:ok, attempt} <- mark_attempt_succeeded(scope, attempt, result) do
        {:ok, Map.put(result, :attempt, attempt)}
      else
        [] -> {:skip, :no_accepted_observations}
        {:error, reason} -> {:error, reason}
      end

    emit_dream_result(scope, memory_session, result, started_at)
    result
  end

  defp create_attempt(scope, memory_session, observations) do
    ReasoningAttempts.create_started(scope, memory_session, %{
      attempt_type: "dream",
      schema_name: @schema_name,
      schema_version: @schema_version,
      schema_hash: schema_hash(),
      input_hash: PeerCardDeriver.input_hash(observations),
      source_start_sequence: source_start_sequence(observations),
      source_end_sequence: source_end_sequence(observations),
      source_message_ids: source_message_ids(observations),
      source_event_ids: source_event_ids(observations),
      metadata: %{
        "task" => "dream_consolidation",
        "source_observation_ids" => Enum.map(observations, & &1.id),
        "source_observation_count" => length(observations)
      }
    })
  end

  defp persist_consolidation(scope, memory_session, attempt, observations) do
    Repo.transaction(fn ->
      AgentMemory.SourceEligibility.lock!(scope, memory_session, observations)

      with {:ok, peers} <- memory_peers(scope, memory_session),
           {:ok, conclusions} <-
             promote_conclusions(scope, memory_session, attempt, observations),
           {:ok, peer_cards} <- refresh_peer_cards(scope, memory_session, peers, observations) do
        %{
          conclusions: conclusions,
          peer_cards: peer_cards,
          source_observation_ids: Enum.map(observations, & &1.id)
        }
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp promote_conclusions(scope, memory_session, attempt, observations) do
    observations
    |> conclusion_candidates()
    |> Enum.reduce_while({:ok, []}, fn attrs, {:ok, promoted} ->
      attrs = Map.put(attrs, :reasoning_attempt_id, attempt.id)

      if existing_conclusion?(scope, memory_session, attrs) do
        {:cont, {:ok, promoted}}
      else
        case AgentMemory.create_conclusion(scope, memory_session, attrs) do
          {:ok, conclusion} -> {:cont, {:ok, [conclusion | promoted]}}
          {:error, changeset} -> {:halt, {:error, changeset}}
        end
      end
    end)
    |> case do
      {:ok, promoted} -> {:ok, Enum.reverse(promoted)}
      error -> error
    end
  end

  defp refresh_peer_cards(scope, memory_session, peers, observations) do
    observations
    |> PeerCardDeriver.derive_entries()
    |> Enum.reduce_while({:ok, []}, fn entry, {:ok, refreshed} ->
      attrs = peer_card_attrs(entry, peers, memory_session, scope)

      if existing_peer_card?(scope, attrs) do
        {:cont, {:ok, refreshed}}
      else
        case AgentMemory.create_peer_card(scope, attrs) do
          {:ok, peer_card} -> {:cont, {:ok, [peer_card | refreshed]}}
          {:error, changeset} -> {:halt, {:error, changeset}}
        end
      end
    end)
    |> case do
      {:ok, refreshed} -> {:ok, Enum.reverse(refreshed)}
      error -> error
    end
  end

  defp peer_card_attrs(entry, peers, memory_session, scope) do
    %{
      entry_type: entry["entry_type"],
      content: entry["content"],
      source_observation_id: entry["source_observation_id"],
      source_observation_ids: entry["source_observation_ids"],
      source_message_ids: entry["source_message_ids"],
      source_start_sequence: entry["source_start_sequence"],
      source_end_sequence: entry["source_end_sequence"],
      privacy_class: entry["privacy_class"],
      retention_policy: entry["retention_policy"],
      metadata: entry["metadata"],
      observer_peer_id: peers.assistant.id,
      observed_peer_id: peers.shopper.id,
      chat_session_id: memory_session.chat_session_id,
      position: next_peer_card_position(scope, peers.shopper, entry["entry_type"])
    }
  end

  defp conclusion_candidates(observations) do
    observations
    |> Enum.filter(&(&1.level in ["explicit", "commitment", "contradiction"]))
    |> Enum.map(fn observation ->
      %{
        observer_peer_id: observation.observer_peer_id,
        observed_peer_id: observation.observed_peer_id,
        source_observation_id: observation.id,
        source_observation_ids: [observation.id],
        conclusion_type: conclusion_type(observation),
        status: "accepted",
        content: conclusion_content(observation),
        confidence: observation.confidence,
        source_start_sequence: observation.source_start_sequence,
        source_end_sequence: observation.source_end_sequence,
        source_message_ids: observation.source_message_ids,
        source_event_ids: observation.source_event_ids,
        privacy_class: "derived",
        retention_policy: "durable_memory",
        metadata: %{
          "source" => "dream_consolidation",
          "source_observation_level" => observation.level
        }
      }
    end)
  end

  defp conclusion_type(%Observation{level: "contradiction"}), do: "contradiction"
  defp conclusion_type(_observation), do: "current_state"

  defp conclusion_content(%Observation{level: "contradiction", content: content}),
    do: "Contradiction tracked: #{content}"

  defp conclusion_content(%Observation{content: content}), do: "Consolidated memory: #{content}"

  defp mark_attempt_succeeded(scope, attempt, result) do
    output = %{
      "schema_name" => @schema_name,
      "schema_version" => @schema_version,
      "source_observation_ids" => result.source_observation_ids,
      "conclusion_ids" => Enum.map(result.conclusions, & &1.id),
      "peer_card_ids" => Enum.map(result.peer_cards, & &1.id),
      "conclusion_count" => length(result.conclusions),
      "peer_card_count" => length(result.peer_cards)
    }

    {:ok, response} =
      Response.new(%{
        content: Jason.encode!(output),
        provider: "local",
        model: "deterministic",
        usage: %Usage{},
        latency_ms: 0
      })

    ReasoningAttempts.mark_succeeded(scope, attempt, response, output)
  end

  defp accepted_observations(scope, memory_session, opts) do
    Observation
    |> where([observation], observation.tenant_id == ^scope.tenant_id)
    |> where([observation], observation.agent_memory_session_id == ^memory_session.id)
    |> where([observation], observation.status == "accepted")
    |> AgentMemory.SourceEligibility.eligible()
    |> order_by([observation], asc: observation.source_end_sequence, asc: observation.id)
    |> limit(^max_observations(opts))
    |> Repo.all()
  end

  defp memory_peers(scope, memory_session) do
    with {:ok, assistant} <-
           AgentMemory.upsert_peer(scope, %{
             peer_key: Peer.assistant_key(),
             peer_type: "assistant",
             display_label: "Assistant"
           }),
         {:ok, shopper} <-
           AgentMemory.upsert_peer(scope, %{
             peer_key: Peer.shopper_key(memory_session.session_key),
             peer_type: "shopper",
             display_label: "Shopper"
           }) do
      {:ok, %{assistant: assistant, shopper: shopper}}
    end
  end

  defp next_peer_card_position(scope, shopper_peer, entry_type) do
    scope
    |> AgentMemory.list_peer_cards(shopper_peer,
      entry_type: entry_type,
      limit: AgenticAssistantPlatformVe.AgentMemory.PeerCard.max_items_per_type()
    )
    |> length()
    |> Kernel.+(1)
    |> min(AgenticAssistantPlatformVe.AgentMemory.PeerCard.max_items_per_type())
  end

  defp existing_conclusion?(scope, memory_session, attrs) do
    Conclusion
    |> where([conclusion], conclusion.tenant_id == ^scope.tenant_id)
    |> where([conclusion], conclusion.chat_session_id == ^memory_session.chat_session_id)
    |> where([conclusion], conclusion.conclusion_type == ^attrs.conclusion_type)
    |> where([conclusion], conclusion.content_hash == ^content_hash(attrs.content))
    |> where([conclusion], conclusion.source_start_sequence == ^attrs.source_start_sequence)
    |> where([conclusion], conclusion.source_end_sequence == ^attrs.source_end_sequence)
    |> Repo.exists?()
  end

  defp existing_peer_card?(scope, attrs) do
    PeerCard
    |> where([card], card.tenant_id == ^scope.tenant_id)
    |> where([card], card.observer_peer_id == ^attrs.observer_peer_id)
    |> where([card], card.observed_peer_id == ^attrs.observed_peer_id)
    |> where([card], card.entry_type == ^attrs.entry_type)
    |> where([card], card.content_hash == ^content_hash(attrs.content))
    |> Repo.exists?()
  end

  defp source_start_sequence(observations) do
    observations |> Enum.map(& &1.source_start_sequence) |> Enum.reject(&is_nil/1) |> Enum.min()
  end

  defp source_end_sequence(observations) do
    observations |> Enum.map(& &1.source_end_sequence) |> Enum.reject(&is_nil/1) |> Enum.max()
  end

  defp source_message_ids(observations) do
    observations |> Enum.flat_map(& &1.source_message_ids) |> Enum.uniq()
  end

  defp source_event_ids(observations) do
    observations |> Enum.flat_map(& &1.source_event_ids) |> Enum.uniq()
  end

  defp ensure_memory_session(%Scope{} = scope, %MemorySession{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp schema_hash, do: :crypto.hash(:sha256, @schema_name)
  defp content_hash(content) when is_binary(content), do: :crypto.hash(:sha256, content)

  defp max_observations(opts) do
    opts
    |> Keyword.get(:max_observations)
    |> positive_integer(config_value(:max_observations, @default_max_observations))
  end

  defp config_value(key, default) do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:dream, [])
    |> Keyword.get(key, default)
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default

  defp emit_dream_result(scope, memory_session, {:ok, result}, started_at) do
    duration_ms = duration_ms(started_at)
    attempt = result.attempt

    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: memory_session.chat_session_id,
      agent_memory_session_id: memory_session.id,
      operation: "dream",
      memory_product: "consolidated_memory",
      status: "succeeded",
      provider: attempt.provider,
      model: attempt.model,
      schema_name: attempt.schema_name,
      schema_version: attempt.schema_version,
      source_start_sequence: attempt.source_start_sequence,
      source_end_sequence: attempt.source_end_sequence,
      source_message_count: length(attempt.source_message_ids || []),
      source_event_count: length(attempt.source_event_ids || []),
      source_observation_count: length(result.source_observation_ids || []),
      conclusion_count: length(result.conclusions || []),
      peer_card_count: length(result.peer_cards || []),
      input_tokens: attempt.input_tokens || 0,
      output_tokens: attempt.output_tokens || 0,
      latency_ms: duration_ms
    }

    MemoryTelemetry.execute(
      [:dream, :stop],
      %{
        source_observation_count: metadata.source_observation_count,
        conclusion_count: metadata.conclusion_count,
        peer_card_count: metadata.peer_card_count,
        latency_ms: duration_ms
      },
      metadata
    )

    MemoryTelemetry.record_usage(scope, [:dream], metadata,
      reference_type: "agent_memory_reasoning_attempt",
      reference_id: attempt.id,
      idempotency_key: "agent_memory_dream:#{attempt.id}:succeeded"
    )
  end

  defp emit_dream_result(scope, memory_session, {:skip, :no_accepted_observations}, _started_at) do
    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: memory_session.chat_session_id,
      agent_memory_session_id: memory_session.id,
      operation: "dream",
      status: "skipped",
      reason: "no_accepted_observations",
      source_observation_count: 0,
      conclusion_count: 0,
      peer_card_count: 0
    }

    MemoryTelemetry.execute(
      [:dream, :skip],
      %{source_observation_count: 0, conclusion_count: 0, peer_card_count: 0},
      metadata
    )

    MemoryTelemetry.record_usage(scope, [:dream], metadata,
      reference_id: memory_session.id,
      idempotency_key: "agent_memory_dream:#{memory_session.id}:no_accepted_observations"
    )
  end

  defp emit_dream_result(scope, memory_session, {:error, reason}, started_at) do
    duration_ms = duration_ms(started_at)

    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: memory_session.chat_session_id,
      agent_memory_session_id: memory_session.id,
      operation: "dream",
      status: "failed",
      error_type: safe_error_type(reason),
      latency_ms: duration_ms
    }

    MemoryTelemetry.execute([:dream, :exception], %{latency_ms: duration_ms}, metadata)

    MemoryTelemetry.record_usage(scope, [:dream], metadata,
      reference_id: memory_session.id,
      idempotency_key: "agent_memory_dream:#{memory_session.id}:failed"
    )
  end

  defp duration_ms(started_at), do: max(System.monotonic_time(:millisecond) - started_at, 0)

  defp safe_error_type(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error_type(%{errors: _errors}), do: "changeset"
  defp safe_error_type(_reason), do: "unknown"
end
