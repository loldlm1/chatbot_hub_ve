defmodule AgenticAssistantPlatformVe.AgentMemory.Deriver do
  @moduledoc """
  Runs specialist LLM attempts that derive candidate AgentMemory products.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract
  alias AgenticAssistantPlatformVe.AgentMemory.Prompts.MemoryDeriver
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttemptRunner
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentMemory.Telemetry, as: MemoryTelemetry
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error, as: LLMError
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def derive(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    if enabled?(opts) do
      case opts[:lease] do
        %AgenticAssistantPlatformVe.AgentRuntime.Lease{} -> do_derive(scope, memory_session, opts)
        _ -> {:error, LLMError.new(:provider_unavailable, "Memory execution unavailable")}
      end
    else
      emit_skip(scope, memory_session, "disabled")
      {:skip, :disabled}
    end
  end

  def enabled?(opts \\ []) do
    Keyword.get(opts, :enabled, config_value(:enabled, true)) == true
  end

  defp do_derive(%Scope{} = scope, %MemorySession{} = memory_session, opts) do
    with {:ok, current} <-
           AgenticAssistantPlatformVe.AgentRuntime.MemoryExecution.context(opts[:lease]),
         true <-
           current.scope.tenant_id == scope.tenant_id and
             current.memory_session.id == memory_session.id,
         events when is_list(events) <- current.events,
         selected_events when selected_events != [] <- MemoryDeriver.select_events(events, opts),
         {:ok, request} <-
           MemoryDeriver.build_request(scope, memory_session, selected_events, opts),
         attempt_attrs <- attempt_attrs(selected_events, request) do
      run_attempt(scope, memory_session, attempt_attrs, request, opts)
    else
      false ->
        {:error, LLMError.new(:provider_unavailable, "Memory execution unavailable")}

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

  defp llm_opts(opts), do: Keyword.take(opts, [:lease, :client])

  defp config_value(key, default) do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:derivation, [])
    |> Keyword.get(key, default)
  end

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
