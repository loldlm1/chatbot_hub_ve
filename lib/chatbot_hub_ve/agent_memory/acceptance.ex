defmodule ChatbotHubVe.AgentMemory.Acceptance do
  @moduledoc """
  Promotes validated AgentMemory candidates and quarantines rejected candidates.
  """

  import Ecto.Query

  alias ChatbotHubVe.AgentMemory
  alias ChatbotHubVe.AgentMemory.Contracts.MemoryValidationContract
  alias ChatbotHubVe.AgentMemory.Event
  alias ChatbotHubVe.AgentMemory.PeerCard
  alias ChatbotHubVe.AgentMemory.Prompts.MemoryValidator
  alias ChatbotHubVe.AgentMemory.ReasoningAttempt
  alias ChatbotHubVe.AgentMemory.ReasoningAttemptRunner
  alias ChatbotHubVe.AgentMemory.ReasoningAttempts
  alias ChatbotHubVe.AgentMemory.Session, as: MemorySession
  alias ChatbotHubVe.AgentMemory.Telemetry, as: MemoryTelemetry
  alias ChatbotHubVe.AgentMemory.Validator
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  @default_provider :fake
  @default_model "fake:test"

  def accept_derivation_attempt(
        %Scope{} = scope,
        %MemorySession{} = memory_session,
        %ReasoningAttempt{} = derivation_attempt,
        opts \\ []
      ) do
    with :ok <- ensure_derivation_attempt(scope, memory_session, derivation_attempt),
         {:ok, deterministic} <-
           Validator.validate_output(scope, memory_session, derivation_attempt.sanitized_output),
         {:ok, validation_input} <-
           build_validation_input(scope, memory_session, deterministic, opts),
         {:ok, validation_attempt, validation_output, response} <-
           run_semantic_validation(
             scope,
             memory_session,
             derivation_attempt,
             validation_input,
             opts
           ),
         {:ok, result} <-
           persist_outcome(
             scope,
             memory_session,
             validation_attempt,
             validation_input,
             validation_output,
             response
           ) do
      {:ok, result}
    end
  end

  defp build_validation_input(
         scope,
         memory_session,
         %{accepted: candidates, rejected: rejected},
         opts
       ) do
    events = events_for_candidates(scope, memory_session, candidates)

    with {:ok, request} <-
           maybe_build_request(scope, memory_session, candidates, events, opts) do
      {:ok,
       %{
         candidates: candidates,
         deterministic_rejections: rejected,
         events: events,
         request: request
       }}
    end
  end

  defp maybe_build_request(_scope, _memory_session, [], _events, _opts), do: {:ok, nil}

  defp maybe_build_request(scope, memory_session, candidates, events, opts) do
    MemoryValidator.build_request(scope, memory_session, candidates, events, opts)
  end

  defp create_validation_attempt(scope, memory_session, derivation_attempt, validation_input) do
    ReasoningAttempts.create_started(
      scope,
      memory_session,
      validation_attempt_attrs(derivation_attempt, validation_input)
    )
  end

  defp validation_attempt_attrs(derivation_attempt, validation_input) do
    %{
      attempt_type: "memory_validation",
      schema_name: MemoryValidationContract.schema_name(),
      schema_version: MemoryValidationContract.schema_version(),
      schema_hash: MemoryValidationContract.schema_hash(),
      input_hash: validation_input_hash(validation_input),
      source_start_sequence: derivation_attempt.source_start_sequence,
      source_end_sequence: derivation_attempt.source_end_sequence,
      source_message_ids: derivation_attempt.source_message_ids,
      source_event_ids: derivation_attempt.source_event_ids,
      metadata: %{
        "task" => "memory_validation",
        "derivation_attempt_id" => derivation_attempt.id,
        "candidate_count" => length(validation_input.candidates),
        "deterministic_rejection_count" => length(validation_input.deterministic_rejections),
        "input_token_estimate" => input_token_estimate(validation_input),
        "schema_name" => MemoryValidationContract.schema_name(),
        "schema_version" => MemoryValidationContract.schema_version()
      }
    }
  end

  defp run_semantic_validation(
         scope,
         memory_session,
         derivation_attempt,
         %{candidates: []} = input,
         _opts
       ) do
    output = %{
      "schema_name" => MemoryValidationContract.schema_name(),
      "schema_version" => MemoryValidationContract.schema_version(),
      "decisions" => []
    }

    {:ok, response} =
      Response.new(%{
        content: Jason.encode!(output),
        provider: "local",
        model: "deterministic",
        usage: %Usage{},
        latency_ms: 0
      })

    with {:ok, validation_attempt} <-
           create_validation_attempt(scope, memory_session, derivation_attempt, input) do
      {:ok, validation_attempt, output, response}
    end
  end

  defp run_semantic_validation(scope, memory_session, derivation_attempt, validation_input, opts) do
    candidate_refs = MemoryValidator.candidate_refs(validation_input.candidates)
    attempt_attrs = validation_attempt_attrs(derivation_attempt, validation_input)

    case ReasoningAttemptRunner.complete(
           scope,
           memory_session,
           validation_input.request,
           llm_opts(opts),
           attempt_attrs: attempt_attrs,
           validator: &parse_validation_response(&1, candidate_refs),
           persist_success?: false
         ) do
      {:ok, %{attempt: validation_attempt, output: validation_output, response: response}} ->
        {:ok, validation_attempt, validation_output, response}

      {:error, %{attempts: attempts, reason: %LLMError{} = error}} ->
        failed_attempt = List.last(attempts)
        emit_failed_attempt(scope, {:ok, failed_attempt}, failed_attempt, error)
        {:error, error}

      {:error, %LLMError{} = error} ->
        {:error, error}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp parse_validation_response(%Response{} = response, candidate_refs) do
    case MemoryValidationContract.parse(response.content, candidate_refs) do
      {:ok, output} ->
        {:ok, output}

      {:error, reason} ->
        {:error,
         LLMError.invalid_response("Memory validation output failed contract", %{
           "contract_failure" => contract_failure(reason)
         })}
    end
  end

  defp contract_failure({:invalid_json, _schema}), do: "invalid_json"
  defp contract_failure({:invalid_root_keys, _keys}), do: "missing_required_fields"
  defp contract_failure(_reason), do: "invalid_shape"

  defp persist_outcome(
         scope,
         memory_session,
         validation_attempt,
         validation_input,
         validation_output,
         response
       ) do
    decisions_by_ref = decisions_by_ref(validation_output)

    {supported_candidates, semantic_rejections} =
      validation_input.candidates
      |> Enum.split_with(fn candidate ->
        get_in(decisions_by_ref, [candidate["candidate_ref"], "status"]) == "supported"
      end)
      |> then(fn {supported, rejected_or_missing} ->
        {supported, Enum.map(rejected_or_missing, &semantic_rejection(&1, decisions_by_ref))}
      end)

    rejected_candidates = validation_input.deterministic_rejections ++ semantic_rejections

    sanitized_output =
      validation_audit_output(validation_output, supported_candidates, rejected_candidates)

    result =
      Repo.transaction(fn ->
        with {:ok, promoted} <-
               promote_candidates(scope, memory_session, validation_attempt, supported_candidates),
             {:ok, updated_attempt} <-
               ReasoningAttempts.mark_succeeded(
                 scope,
                 validation_attempt,
                 response,
                 sanitized_output,
                 metadata: %{
                   "accepted_candidate_count" => length(supported_candidates),
                   "quarantined_candidate_count" => length(rejected_candidates)
                 }
               ) do
          %{
            validation_attempt: updated_attempt,
            accepted: promoted,
            rejected: rejected_candidates
          }
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    emit_validation_outcome(scope, result, validation_input)
    result
  end

  defp promote_candidates(scope, memory_session, validation_attempt, candidates) do
    with {:ok, peers} <- memory_peers(scope, memory_session) do
      Enum.reduce_while(candidates, {:ok, []}, fn candidate, {:ok, promoted} ->
        case promote_candidate(scope, memory_session, validation_attempt, peers, candidate) do
          {:ok, promoted_item} -> {:cont, {:ok, [promoted_item | promoted]}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)
      |> case do
        {:ok, promoted} -> {:ok, Enum.reverse(promoted)}
        error -> error
      end
    end
  end

  defp promote_candidate(
         scope,
         memory_session,
         validation_attempt,
         peers,
         %{
           "product_type" => "observation"
         } = candidate
       ) do
    attrs =
      %{
        observer_peer_id: peers.assistant.id,
        observed_peer_id: peers.shopper.id,
        source_event_id: candidate["source_event_id"],
        level: candidate["level"],
        status: "accepted",
        content: candidate["content"],
        confidence: candidate["confidence"],
        source_start_sequence: candidate["source_start_sequence"],
        source_end_sequence: candidate["source_end_sequence"],
        source_message_ids: candidate["source_message_ids"],
        source_event_ids: candidate["source_event_ids"],
        privacy_class: candidate["privacy_class"],
        retention_policy: candidate["retention_policy"],
        expires_at: candidate["expires_at"],
        metadata: product_metadata(validation_attempt, candidate)
      }

    case AgentMemory.create_observation(scope, memory_session, attrs) do
      {:ok, observation} -> {:ok, %{type: :observation, item: observation}}
      {:error, changeset} -> maybe_duplicate(:observation, changeset)
    end
  end

  defp promote_candidate(
         scope,
         memory_session,
         validation_attempt,
         peers,
         %{
           "product_type" => "conclusion"
         } = candidate
       ) do
    attrs = %{
      observer_peer_id: peers.assistant.id,
      observed_peer_id: peers.shopper.id,
      reasoning_attempt_id: validation_attempt.id,
      conclusion_type: candidate["conclusion_type"],
      status: "accepted",
      content: candidate["content"],
      confidence: candidate["confidence"],
      source_start_sequence: candidate["source_start_sequence"],
      source_end_sequence: candidate["source_end_sequence"],
      source_message_ids: candidate["source_message_ids"],
      source_event_ids: candidate["source_event_ids"],
      source_observation_ids: [],
      privacy_class: candidate["privacy_class"],
      retention_policy: candidate["retention_policy"],
      expires_at: candidate["expires_at"],
      metadata: product_metadata(validation_attempt, candidate)
    }

    case AgentMemory.create_conclusion(scope, memory_session, attrs) do
      {:ok, conclusion} -> {:ok, %{type: :conclusion, item: conclusion}}
      {:error, changeset} -> maybe_duplicate(:conclusion, changeset)
    end
  end

  defp promote_candidate(
         scope,
         memory_session,
         validation_attempt,
         peers,
         %{
           "product_type" => "peer_card"
         } = candidate
       ) do
    attrs = %{
      observer_peer_id: peers.assistant.id,
      observed_peer_id: peers.shopper.id,
      chat_session_id: memory_session.chat_session_id,
      entry_type: candidate["entry_type"],
      status: "active",
      content: candidate["content"],
      position: next_peer_card_position(scope, peers.shopper, candidate["entry_type"]),
      source_start_sequence: candidate["source_start_sequence"],
      source_end_sequence: candidate["source_end_sequence"],
      source_message_ids: candidate["source_message_ids"],
      source_observation_ids: [],
      privacy_class: candidate["privacy_class"],
      retention_policy: candidate["retention_policy"],
      expires_at: candidate["expires_at"],
      metadata: product_metadata(validation_attempt, candidate)
    }

    case AgentMemory.create_peer_card(scope, attrs) do
      {:ok, peer_card} -> {:ok, %{type: :peer_card, item: peer_card}}
      {:error, changeset} -> maybe_duplicate(:peer_card, changeset)
    end
  end

  defp promote_candidate(_scope, _memory_session, _validation_attempt, _peers, candidate),
    do: {:error, {:unsupported_candidate_type, candidate["product_type"]}}

  defp memory_peers(scope, memory_session) do
    with {:ok, assistant} <-
           AgentMemory.upsert_peer(scope, %{
             peer_key: ChatbotHubVe.AgentMemory.Peer.assistant_key(),
             peer_type: "assistant",
             display_label: "Assistant"
           }),
         {:ok, shopper} <-
           AgentMemory.upsert_peer(scope, %{
             peer_key: ChatbotHubVe.AgentMemory.Peer.shopper_key(memory_session.session_key),
             peer_type: "shopper",
             display_label: "Shopper"
           }) do
      {:ok, %{assistant: assistant, shopper: shopper}}
    end
  end

  defp validation_audit_output(validation_output, supported_candidates, rejected_candidates) do
    %{
      "schema_name" => MemoryValidationContract.schema_name(),
      "schema_version" => MemoryValidationContract.schema_version(),
      "decisions" => validation_output["decisions"],
      "accepted_candidate_refs" => Enum.map(supported_candidates, & &1["candidate_ref"]),
      "rejected_candidates" => rejected_candidates,
      "accepted_count" => length(supported_candidates),
      "rejected_count" => length(rejected_candidates)
    }
  end

  defp semantic_rejection(candidate, decisions_by_ref) do
    decision = decisions_by_ref[candidate["candidate_ref"]]

    candidate
    |> Validator.safe_rejection("semantic_#{decision_status(decision)}")
    |> Map.put("decision_status", decision_status(decision))
    |> Map.put("semantic_reason", semantic_reason(decision))
  end

  defp decision_status(%{"status" => status}), do: status
  defp decision_status(_decision), do: "ambiguous"

  defp semantic_reason(%{"reason" => reason}), do: reason
  defp semantic_reason(_decision), do: "missing_validation_decision"

  defp decisions_by_ref(validation_output) do
    validation_output
    |> Map.get("decisions", [])
    |> Map.new(fn decision -> {decision["candidate_ref"], decision} end)
  end

  defp product_metadata(validation_attempt, candidate) do
    %{
      "candidate_ref" => candidate["candidate_ref"],
      "risk_category" => candidate["risk_category"],
      "validation_attempt_id" => validation_attempt.id
    }
  end

  defp next_peer_card_position(scope, shopper_peer, entry_type) do
    scope
    |> AgentMemory.list_peer_cards(shopper_peer,
      entry_type: entry_type,
      limit: PeerCard.max_items_per_type()
    )
    |> length()
    |> Kernel.+(1)
    |> min(PeerCard.max_items_per_type())
  end

  defp events_for_candidates(_scope, _memory_session, []), do: []

  defp events_for_candidates(scope, memory_session, candidates) do
    event_ids =
      candidates
      |> MemoryValidator.source_event_ids()

    Event
    |> where([event], event.tenant_id == ^scope.tenant_id)
    |> where([event], event.agent_memory_session_id == ^memory_session.id)
    |> where([event], event.id in ^event_ids)
    |> order_by([event], asc: event.inserted_at, asc: event.id)
    |> Repo.all()
  end

  defp validation_input_hash(%{
         request: nil,
         candidates: candidates,
         deterministic_rejections: rejected
       }) do
    ReasoningAttempts.hash(%{
      "candidate_refs" => MemoryValidator.candidate_refs(candidates),
      "deterministic_rejections" => Enum.map(rejected, & &1["candidate_ref"])
    })
  end

  defp validation_input_hash(%{request: _request, candidates: candidates, events: events}) do
    MemoryValidator.input_hash(candidates, events)
  end

  defp input_token_estimate(%{request: nil}), do: 0
  defp input_token_estimate(%{request: request}), do: request.metadata["input_token_estimate"]

  defp maybe_duplicate(type, %Ecto.Changeset{} = changeset) do
    if duplicate_changeset?(changeset) do
      {:ok, %{type: type, item: :duplicate}}
    else
      {:error, changeset}
    end
  end

  defp duplicate_changeset?(%Ecto.Changeset{errors: errors}) do
    Enum.any?(errors, fn {_field, {_message, opts}} ->
      Keyword.get(opts, :constraint) == :unique
    end)
  end

  defp ensure_derivation_attempt(
         %Scope{} = scope,
         %MemorySession{} = memory_session,
         %ReasoningAttempt{} = attempt
       ) do
    cond do
      memory_session.tenant_id != scope.tenant_id ->
        {:error, :not_found}

      attempt.tenant_id != scope.tenant_id ->
        {:error, :not_found}

      attempt.agent_memory_session_id != memory_session.id ->
        {:error, :not_found}

      attempt.attempt_type != "memory_derivation" ->
        {:error, :invalid_attempt_type}

      attempt.status != "succeeded" ->
        {:error, :attempt_not_succeeded}

      true ->
        :ok
    end
  end

  defp llm_opts(opts) do
    base_opts = [
      provider: Keyword.get(opts, :provider, config_value(:provider, @default_provider)),
      model: Keyword.get(opts, :model, config_value(:model, @default_model)),
      skip_model_catalog_validation: Keyword.get(opts, :skip_model_catalog_validation, true),
      structured_outputs: true,
      response_format: MemoryValidationContract.response_format()
    ]

    base_opts
    |> maybe_put_opt(:provider_module, Keyword.get(opts, :provider_module))
    |> maybe_put_opt(:route_id, Keyword.get(opts, :route_id))
    |> maybe_put_opt(:route_ids, Keyword.get(opts, :route_ids, config_value(:route_ids, [])))
    |> maybe_put_opt(:models, Keyword.get(opts, :models))
    |> maybe_put_opt(:provider_policy, Keyword.get(opts, :provider_policy))
    |> maybe_put_opt(:reasoning_policy, Keyword.get(opts, :reasoning_policy))
    |> maybe_put_opt(:reasoning, Keyword.get(opts, :reasoning))
    |> maybe_put_opt(
      :openrouter_provider_strategy,
      Keyword.get(opts, :openrouter_provider_strategy)
    )
    |> maybe_put_opt(:timeout, Keyword.get(opts, :timeout))
    |> maybe_put_opt(:max_attempts, Keyword.get(opts, :max_attempts))
    |> maybe_put_opt(:llm_response_retry_budget, Keyword.get(opts, :llm_response_retry_budget))
  end

  defp config_value(key, default) do
    :chatbot_hub_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:validation, [])
    |> Keyword.get(key, default)
  end

  defp emit_validation_outcome(scope, {:ok, result}, validation_input) do
    attempt = result.validation_attempt

    accepted_count = length(result.accepted)
    rejected_count = length(result.rejected)

    metadata =
      attempt_metadata(scope, attempt)
      |> Map.merge(%{
        status: "succeeded",
        candidate_count: length(validation_input.candidates),
        accepted_count: accepted_count,
        rejected_count: rejected_count,
        quarantined_count: rejected_count
      })
      |> Map.merge(promoted_counts(result.accepted))

    MemoryTelemetry.execute(
      [:validation, :stop],
      %{
        candidate_count: metadata.candidate_count,
        accepted_count: accepted_count,
        rejected_count: rejected_count,
        latency_ms: attempt.latency_ms || 0
      },
      metadata
    )

    MemoryTelemetry.record_usage(scope, [:validation], metadata,
      reference_type: "agent_memory_reasoning_attempt",
      reference_id: attempt.id,
      idempotency_key: "agent_memory_validation:#{attempt.id}:succeeded"
    )
  end

  defp emit_validation_outcome(_scope, _result, _validation_input), do: :ok

  defp emit_failed_attempt(scope, {:ok, failed_attempt}, _attempt, %LLMError{} = error) do
    metadata =
      scope
      |> attempt_metadata(failed_attempt)
      |> Map.merge(%{
        status: "failed",
        error_type: Atom.to_string(error.type),
        failure_category: LLMError.failure_category(error)
      })

    MemoryTelemetry.execute([:validation, :exception], %{latency_ms: 0}, metadata)

    MemoryTelemetry.record_usage(scope, [:validation], metadata,
      reference_type: "agent_memory_reasoning_attempt",
      reference_id: failed_attempt.id,
      idempotency_key: "agent_memory_validation:#{failed_attempt.id}:failed"
    )
  end

  defp emit_failed_attempt(scope, _result, attempt, %LLMError{} = error) do
    metadata =
      scope
      |> attempt_metadata(attempt)
      |> Map.merge(%{
        status: "failed",
        error_type: Atom.to_string(error.type),
        failure_category: LLMError.failure_category(error)
      })

    MemoryTelemetry.execute([:validation, :exception], %{latency_ms: 0}, metadata)
  end

  defp attempt_metadata(%Scope{} = scope, %ReasoningAttempt{} = attempt) do
    %{
      tenant_id: scope.tenant_id,
      chat_session_id: attempt.chat_session_id,
      agent_memory_session_id: attempt.agent_memory_session_id,
      operation: "validation",
      memory_product: "candidate_memory",
      provider: attempt.provider,
      model: attempt.model,
      schema_name: attempt.schema_name,
      schema_version: attempt.schema_version,
      source_start_sequence: attempt.source_start_sequence,
      source_end_sequence: attempt.source_end_sequence,
      source_event_count: length(attempt.source_event_ids || []),
      source_message_count: length(attempt.source_message_ids || []),
      input_tokens: attempt.input_tokens || 0,
      output_tokens: attempt.output_tokens || 0,
      latency_ms: attempt.latency_ms || 0
    }
  end

  defp promoted_counts(promoted) do
    %{
      observation_count: Enum.count(promoted, &(&1.type == :observation)),
      conclusion_count: Enum.count(promoted, &(&1.type == :conclusion)),
      peer_card_count: Enum.count(promoted, &(&1.type == :peer_card))
    }
  end

  defp maybe_put_opt(opts, _key, nil), do: opts
  defp maybe_put_opt(opts, _key, []), do: opts
  defp maybe_put_opt(opts, key, value), do: Keyword.put(opts, key, value)
end
