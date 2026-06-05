defmodule ChatbotHubVe.AgentMemory.Deriver do
  @moduledoc """
  Runs specialist LLM attempts that derive candidate AgentMemory products.
  """

  alias ChatbotHubVe.AgentMemory
  alias ChatbotHubVe.AgentMemory.Contracts.MemoryDerivationContract
  alias ChatbotHubVe.AgentMemory.Prompts.MemoryDeriver
  alias ChatbotHubVe.AgentMemory.ReasoningAttemptRunner
  alias ChatbotHubVe.AgentMemory.Session, as: MemorySession
  alias ChatbotHubVe.AgentMemory.Telemetry, as: MemoryTelemetry
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.Tenants.Scope

  @default_max_events 24
  @default_provider :fake
  @default_model "fake:test"

  def derive(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    if enabled?(opts) do
      do_derive(scope, memory_session, opts)
    else
      emit_skip(scope, memory_session, "disabled")
      {:skip, :disabled}
    end
  end

  def enabled?(opts \\ []) do
    Keyword.get(opts, :enabled, config_value(:enabled, true)) == true
  end

  defp do_derive(%Scope{} = scope, %MemorySession{} = memory_session, opts) do
    with events when is_list(events) <-
           AgentMemory.list_events(scope, memory_session, limit: max_events(opts)),
         selected_events when selected_events != [] <- MemoryDeriver.select_events(events, opts),
         {:ok, request} <-
           MemoryDeriver.build_request(scope, memory_session, selected_events, opts),
         attempt_attrs <- attempt_attrs(selected_events, request) do
      run_attempt(scope, memory_session, attempt_attrs, request, opts)
    else
      [] ->
        emit_skip(scope, memory_session, "no_events")
        {:skip, :no_events}

      {:error, reason} ->
        {:error, reason}

      {:skip, reason} ->
        {:skip, reason}
    end
  end

  defp attempt_attrs(events, request) do
    selected_metadata = MemoryDeriver.selected_metadata(events)

    %{
      attempt_type: "memory_derivation",
      schema_name: MemoryDerivationContract.schema_name(),
      schema_version: MemoryDerivationContract.schema_version(),
      schema_hash: MemoryDerivationContract.schema_hash(),
      input_hash: selected_metadata["input_hash"],
      source_start_sequence: selected_metadata["source_start_sequence"],
      source_end_sequence: selected_metadata["source_end_sequence"],
      source_message_ids: selected_metadata["source_message_ids"],
      source_event_ids: selected_metadata["source_event_ids"],
      metadata: %{
        "task" => "memory_derivation",
        "source_event_count" => selected_metadata["source_event_count"],
        "input_token_estimate" => request.metadata["input_token_estimate"],
        "schema_name" => MemoryDerivationContract.schema_name(),
        "schema_version" => MemoryDerivationContract.schema_version()
      }
    }
  end

  defp run_attempt(scope, memory_session, attempt_attrs, request, opts) do
    case ReasoningAttemptRunner.complete(scope, memory_session, request, llm_opts(opts),
           attempt_attrs: attempt_attrs,
           validator: &parse_response/1,
           success_metadata: &candidate_count_metadata/1
         ) do
      {:ok, %{attempt: attempt, output: sanitized_output}} ->
        emit_succeeded_attempt(scope, {:ok, attempt}, sanitized_output)
        {:ok, attempt}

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

  defp parse_response(%Response{} = response) do
    case MemoryDerivationContract.parse(response.content) do
      {:ok, sanitized_output} ->
        {:ok, sanitized_output}

      {:error, reason} ->
        {:error,
         LLMError.invalid_response("Memory derivation output failed contract", %{
           "contract_failure" => contract_failure(reason)
         })}
    end
  end

  defp contract_failure({:invalid_json, _schema}), do: "invalid_json"
  defp contract_failure({:missing_root_keys, _keys}), do: "missing_required_fields"
  defp contract_failure(_reason), do: "invalid_shape"

  defp candidate_count_metadata(sanitized_output) do
    %{
      "candidate_observation_count" => length(List.wrap(sanitized_output["observations"])),
      "candidate_commitment_count" =>
        length(List.wrap(sanitized_output["assistant_commitments"])),
      "candidate_conclusion_count" => length(List.wrap(sanitized_output["candidate_conclusions"]))
    }
  end

  defp llm_opts(opts) do
    base_opts = [
      provider: Keyword.get(opts, :provider, config_value(:provider, @default_provider)),
      model: Keyword.get(opts, :model, config_value(:model, @default_model)),
      skip_model_catalog_validation: Keyword.get(opts, :skip_model_catalog_validation, true),
      structured_outputs: true,
      response_format: MemoryDerivationContract.response_format()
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

  defp max_events(opts) do
    opts
    |> Keyword.get(:max_events)
    |> positive_integer(config_value(:max_events, @default_max_events))
  end

  defp config_value(key, default) do
    :chatbot_hub_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:derivation, [])
    |> Keyword.get(key, default)
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default

  defp maybe_put_opt(opts, _key, nil), do: opts
  defp maybe_put_opt(opts, _key, []), do: opts
  defp maybe_put_opt(opts, key, value), do: Keyword.put(opts, key, value)

  defp emit_succeeded_attempt(scope, {:ok, attempt}, sanitized_output) do
    observation_count = length(List.wrap(sanitized_output["observations"]))
    commitment_count = length(List.wrap(sanitized_output["assistant_commitments"]))
    conclusion_count = length(List.wrap(sanitized_output["candidate_conclusions"]))

    metadata =
      attempt_metadata(scope, attempt)
      |> Map.merge(%{
        status: "succeeded",
        candidate_count: observation_count + commitment_count + conclusion_count,
        observation_count: observation_count + commitment_count,
        conclusion_count: conclusion_count
      })

    MemoryTelemetry.execute(
      [:derivation, :stop],
      %{
        input_tokens: attempt.input_tokens || 0,
        output_tokens: attempt.output_tokens || 0,
        latency_ms: attempt.latency_ms || 0,
        candidate_count: metadata.candidate_count
      },
      metadata
    )

    MemoryTelemetry.record_usage(scope, [:derivation], metadata,
      reference_type: "agent_memory_reasoning_attempt",
      reference_id: attempt.id,
      idempotency_key: "agent_memory_derivation:#{attempt.id}:succeeded"
    )
  end

  defp emit_succeeded_attempt(_scope, _result, _sanitized_output), do: :ok

  defp emit_failed_attempt(scope, {:ok, failed_attempt}, _attempt, %LLMError{} = error) do
    metadata =
      scope
      |> attempt_metadata(failed_attempt)
      |> Map.merge(%{
        status: "failed",
        error_type: Atom.to_string(error.type),
        failure_category: LLMError.failure_category(error)
      })

    MemoryTelemetry.execute([:derivation, :exception], %{latency_ms: 0}, metadata)

    MemoryTelemetry.record_usage(scope, [:derivation], metadata,
      reference_type: "agent_memory_reasoning_attempt",
      reference_id: failed_attempt.id,
      idempotency_key: "agent_memory_derivation:#{failed_attempt.id}:failed"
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

    MemoryTelemetry.execute([:derivation, :exception], %{latency_ms: 0}, metadata)
  end

  defp emit_skip(%Scope{} = scope, %MemorySession{} = memory_session, reason) do
    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: memory_session.chat_session_id,
      agent_memory_session_id: memory_session.id,
      operation: "derivation",
      status: "skipped",
      reason: reason,
      event_count: 0,
      candidate_count: 0
    }

    MemoryTelemetry.execute([:derivation, :skip], %{event_count: 0, candidate_count: 0}, metadata)

    MemoryTelemetry.record_usage(scope, [:derivation], metadata,
      reference_id: memory_session.id,
      idempotency_key: "agent_memory_derivation:#{memory_session.id}:#{reason}"
    )
  end

  defp attempt_metadata(%Scope{} = scope, attempt) do
    %{
      tenant_id: scope.tenant_id,
      chat_session_id: attempt.chat_session_id,
      agent_memory_session_id: attempt.agent_memory_session_id,
      operation: "derivation",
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
end
