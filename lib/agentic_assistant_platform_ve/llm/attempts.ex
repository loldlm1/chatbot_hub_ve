defmodule AgenticAssistantPlatformVe.LLM.Attempts do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.ProviderPathEvents
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StrictSchemaFailure
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage

  @sensitive_metadata_keys ~w(
    prompt prompts content raw_content message messages request response
    provider_request provider_response api_key apikey token secret password
  )

  @safe_metadata_keys ~w(
    response_format_sent
    structured_outputs_sent
    tool_choice_sent
    tool_choice_value
    response_parse_error
    response_top_level_keys
    response_body_type
    message_keys
    message_content_type
    message_content_length
    message_reasoning_type
    message_reasoning_length
    message_reasoning_details_count
    message_refusal_present
    structured_output_contract_version
    structured_output_requested
    structured_output_strict
    structured_output_schema_name
    structured_output_schema_sha256
    structured_output_schema_bytes
    structured_output_provider
    structured_output_model
    structured_output_phase
    provider_usage_input_tokens
    provider_usage_output_tokens
    provider_usage_total_tokens
    provider_usage_cost
    provider_actual_cost_micros
    provider_actual_cost_unit
    usage_source
    total_tokens
    reasoning_tokens
    cached_tokens
    cache_write_tokens
    prompt_audio_tokens
    completion_audio_tokens
    prompt_media_tokens
    completion_media_tokens
    generation_reconciliation_status
    generation_reconciled_at
    generation_id
    generation_provider_name
    generation_finish_reason
    generation_latency_ms
    wall_elapsed_ms
    provider_elapsed_ms
    output_tokens_per_second
    provider_output_tokens_per_second
    response_provider
    response_model
    response_retry_decision
    llm_response_retry_budget
    llm_response_retry_remaining
    native_tool_orchestration
    native_tool_round
    native_tool_names
    native_tool_status
    tool_chain_evidence_status
    tool_loop_conclusion_present
    final_tool_choice_none_sent
    workflow_runtime_source
    workflow_key
    workflow_public_id
    workflow_version_public_id
    assignment_public_id
    environment
    rollout_scope
    gate_decision_public_id
    eval_run_public_id
    live_eval_run_public_id
    graph_hash
    sidecar_hash
    compiled_hash
    compiler_version
    adoption_decision
    canary_strategy
    canary_selection
    observation_status
    rollback_recommendation
    blocked_reason
  )

  def create_started(%Scope{} = scope, attrs) do
    attrs =
      attrs
      |> Map.new()
      |> Map.put(:scope_type, "tenant")
      |> Map.put(:tenant_id, scope.tenant_id)
      |> Map.put(:organization_id, nil)
      |> Map.put_new(:status, "started")
      |> sanitize_attrs()

    %Attempt{}
    |> Attempt.create_changeset(attrs)
    |> Repo.insert()
  end

  def create_started(%RuntimeScope{} = scope, attrs) do
    attrs =
      attrs
      |> Map.new()
      |> Map.merge(RuntimeScope.owner_attrs(scope))
      |> Map.put_new(:status, "started")
      |> sanitize_attrs()

    %Attempt{}
    |> Attempt.create_changeset(attrs)
    |> Repo.insert()
  end

  def mark_succeeded(
        scope,
        %Attempt{} = attempt,
        %Response{} = response,
        %Message{} = assistant_message
      ) do
    with :ok <- ensure_attempt_scope(scope, attempt) do
      usage = response.usage

      attempt
      |> Attempt.update_changeset(%{
        status: "succeeded",
        assistant_message_id: assistant_message.id,
        model: response.model,
        latency_ms: response.latency_ms,
        input_tokens: usage.input_tokens,
        output_tokens: usage.output_tokens,
        estimated_cost_micros: usage.estimated_cost_micros,
        provider_actual_cost_micros: usage.provider_actual_cost_micros,
        error_type: nil,
        error_message: nil,
        metadata:
          safe_metadata(
            attempt.metadata
            |> Kernel.||(%{})
            |> Map.merge(response.metadata)
            |> Map.merge(usage.metadata)
          )
      })
      |> Repo.update()
      |> tap_attempt_io_outcome(scope)
      |> tap_provider_path_event(scope)
      |> tap_usage(scope)
    end
  end

  def mark_intermediate_succeeded(
        scope,
        %Attempt{} = attempt,
        %Response{} = response,
        metadata \\ %{}
      ) do
    with :ok <- ensure_attempt_scope(scope, attempt) do
      usage = response.usage

      attempt
      |> Attempt.update_changeset(%{
        status: "succeeded",
        model: response.model,
        latency_ms: response.latency_ms,
        input_tokens: usage.input_tokens,
        output_tokens: usage.output_tokens,
        estimated_cost_micros: usage.estimated_cost_micros,
        provider_actual_cost_micros: usage.provider_actual_cost_micros,
        error_type: nil,
        error_message: nil,
        metadata:
          safe_metadata(
            attempt.metadata
            |> Kernel.||(%{})
            |> Map.merge(response.metadata)
            |> Map.merge(usage.metadata)
            |> Map.merge(metadata)
          )
      })
      |> Repo.update()
      |> tap_attempt_io_outcome(scope)
      |> tap_provider_path_event(scope)
      |> tap_usage(scope)
    end
  end

  def mark_failed(scope, %Attempt{} = attempt, %Error{} = error, status \\ "failed") do
    with :ok <- ensure_attempt_scope(scope, attempt) do
      metadata =
        attempt.metadata
        |> Kernel.||(%{})
        |> Map.merge(error.metadata)
        |> Map.put("failure_category", Error.failure_category(error))
        |> StrictSchemaFailure.put_metadata(error)

      attempt
      |> Attempt.update_changeset(
        %{
          status: status,
          error_type: Atom.to_string(error.type),
          error_message: Error.sanitize_message(error.message),
          metadata: safe_metadata(metadata)
        }
        |> Map.merge(failed_usage_attrs(error.metadata))
      )
      |> Repo.update()
      |> tap_attempt_io_outcome(scope)
      |> tap_structured_failure(scope, error)
      |> tap_provider_path_event(scope)
      |> tap_usage(scope)
    end
  end

  def mark_failed_from_response(
        scope,
        %Attempt{} = attempt,
        %Error{} = error,
        %Response{} = response,
        status \\ "failed"
      ) do
    with :ok <- ensure_attempt_scope(scope, attempt) do
      usage = response.usage

      metadata =
        attempt.metadata
        |> Kernel.||(%{})
        |> Map.merge(response.metadata)
        |> Map.merge(usage.metadata)
        |> Map.merge(error.metadata)
        |> Map.put("failure_category", Error.failure_category(error))
        |> StrictSchemaFailure.put_metadata(error)

      attempt
      |> Attempt.update_changeset(%{
        status: status,
        model: response.model,
        latency_ms: response.latency_ms,
        input_tokens: usage.input_tokens,
        output_tokens: usage.output_tokens,
        estimated_cost_micros: usage.estimated_cost_micros,
        provider_actual_cost_micros: usage.provider_actual_cost_micros,
        error_type: Atom.to_string(error.type),
        error_message: Error.sanitize_message(error.message),
        metadata: safe_metadata(metadata)
      })
      |> Repo.update()
      |> tap_attempt_io_outcome(scope)
      |> tap_provider_path_event(scope)
      |> tap_usage(scope)
    end
  end

  def merge_metadata(scope, %Attempt{} = attempt, metadata) when is_map(metadata) do
    with :ok <- ensure_attempt_scope(scope, attempt) do
      attempt
      |> Attempt.update_changeset(%{
        metadata:
          safe_metadata(
            attempt.metadata
            |> Kernel.||(%{})
            |> Map.merge(metadata)
          )
      })
      |> Repo.update()
    end
  end

  def merge_metadata(_scope, nil, _metadata), do: {:ok, nil}

  def reconcile_provider_usage(scope, %Attempt{} = attempt, attrs)
      when is_map(attrs) do
    with :ok <- ensure_attempt_scope(scope, attempt) do
      metadata = safe_metadata(Map.merge(attempt.metadata || %{}, attrs[:metadata] || %{}))

      update_attrs =
        %{
          metadata: metadata,
          input_tokens: nonnegative_or_existing(attrs[:input_tokens], attempt.input_tokens),
          output_tokens: nonnegative_or_existing(attrs[:output_tokens], attempt.output_tokens),
          estimated_cost_micros:
            nonnegative_or_existing(attrs[:estimated_cost_micros], attempt.estimated_cost_micros),
          provider_actual_cost_micros:
            nonnegative_or_existing(
              attrs[:provider_actual_cost_micros],
              attempt.provider_actual_cost_micros
            )
        }
        |> Enum.reject(fn {_key, value} -> is_nil(value) end)
        |> Map.new()

      attempt
      |> Attempt.update_changeset(update_attrs)
      |> Repo.update()
      |> tap_attempt_io_outcome(scope)
      |> tap_usage(scope)
    end
  end

  defp tap_structured_failure(
         {:ok, %Attempt{} = attempt} = result,
         %Scope{} = scope,
         %Error{} = error
       ) do
    _ignored = StructuredOutputAudits.capture_failure(scope, attempt, error)
    result
  end

  defp tap_structured_failure(result, _scope, _error), do: result

  defp tap_provider_path_event({:ok, %Attempt{} = attempt} = result, %Scope{} = scope) do
    _ignored = ProviderPathEvents.capture_from_attempt(scope, attempt)
    result
  end

  defp tap_provider_path_event(result, _scope), do: result

  defp tap_attempt_io_outcome({:ok, %Attempt{} = attempt} = result, %Scope{} = scope) do
    _ignored = AttemptIOAudits.update_attempt_outcome(scope, attempt)
    result
  end

  defp tap_attempt_io_outcome(result, _scope), do: result

  def list_for_session(%Scope{} = scope, %Session{} = session) do
    Attempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> where([attempt], attempt.chat_session_id == ^session.id)
    |> order_by([attempt], asc: attempt.attempt_number, asc: attempt.id)
    |> Repo.all()
  end

  def list_for_session(%RuntimeScope{} = scope, %Session{} = session) do
    Attempt
    |> scope_runtime_attempt(scope)
    |> where([attempt], attempt.chat_session_id == ^session.id)
    |> order_by([attempt], asc: attempt.attempt_number, asc: attempt.id)
    |> Repo.all()
  end

  defp ensure_attempt_scope(%Scope{} = scope, %Attempt{} = attempt) do
    if attempt.scope_type in [nil, "tenant"] and attempt.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_attempt_scope(%RuntimeScope{scope_type: "tenant"} = scope, %Attempt{} = attempt) do
    if attempt.scope_type == "tenant" and attempt.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_attempt_scope(
         %RuntimeScope{scope_type: "organization"} = scope,
         %Attempt{} = attempt
       ) do
    if attempt.scope_type == "organization" and
         attempt.organization_id == scope.organization_id and
         attempt.assistant_id == scope.assistant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_attempt_scope(_scope, _attempt), do: {:error, :not_found}

  defp scope_runtime_attempt(query, %RuntimeScope{scope_type: "tenant"} = scope) do
    where(
      query,
      [attempt],
      attempt.scope_type == "tenant" and attempt.tenant_id == ^scope.tenant_id
    )
  end

  defp scope_runtime_attempt(query, %RuntimeScope{scope_type: "organization"} = scope) do
    where(
      query,
      [attempt],
      attempt.scope_type == "organization" and
        attempt.organization_id == ^scope.organization_id and
        attempt.assistant_id == ^scope.assistant_id
    )
  end

  defp sanitize_attrs(attrs) do
    Map.update(attrs, :metadata, %{}, &safe_metadata/1)
  end

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      key = key |> to_string() |> String.slice(0, 120)

      if sensitive_key?(key) do
        acc
      else
        Map.put(acc, key, safe_value(value, [key]))
      end
    end)
  end

  defp safe_metadata(_metadata), do: %{}

  defp failed_usage_attrs(metadata) when is_map(metadata) do
    %{}
    |> maybe_put_integer(
      :latency_ms,
      get_in(metadata, ["provider_correlation", "hub_elapsed_ms"])
    )
    |> maybe_put_integer(:input_tokens, metadata["provider_usage_input_tokens"])
    |> maybe_put_integer(:output_tokens, metadata["provider_usage_output_tokens"])
    |> maybe_put_integer(:provider_actual_cost_micros, metadata["provider_actual_cost_micros"])
  end

  defp failed_usage_attrs(_metadata), do: %{}

  defp maybe_put_integer(attrs, key, value) when is_integer(value) and value >= 0,
    do: Map.put(attrs, key, value)

  defp maybe_put_integer(attrs, key, value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer >= 0 -> Map.put(attrs, key, integer)
      _other -> attrs
    end
  end

  defp maybe_put_integer(attrs, _key, _value), do: attrs

  defp nonnegative_or_existing(value, _existing) when is_integer(value) and value > 0, do: value
  defp nonnegative_or_existing(0, existing) when existing in [nil, 0], do: 0
  defp nonnegative_or_existing(_value, existing), do: existing

  defp sensitive_key?(key) do
    normalized = key |> to_string() |> String.downcase()

    normalized not in @safe_metadata_keys and
      (JSONSanitizer.hidden_reasoning_key?(normalized) or
         normalized == "reasoning" or
         Enum.any?(@sensitive_metadata_keys, &String.contains?(normalized, &1)))
  end

  defp safe_value(value, path) when is_binary(value) do
    value
    |> JSONSanitizer.redact_string(path)
    |> String.slice(0, 500)
  end

  defp safe_value(value, _path) when is_integer(value) or is_boolean(value) or is_nil(value),
    do: value

  defp safe_value(value, _path) when is_float(value), do: value

  defp safe_value(value, path) when is_map(value) do
    value
    |> Enum.reduce(%{}, fn {key, nested_value}, acc ->
      key = key |> to_string() |> String.slice(0, 120)

      if sensitive_key?(key) do
        acc
      else
        Map.put(acc, key, safe_value(nested_value, [key | path]))
      end
    end)
  end

  defp safe_value(value, path) when is_list(value) do
    value
    |> Enum.take(50)
    |> Enum.map(&safe_value(&1, path))
  end

  defp safe_value(value, _path), do: value |> inspect() |> String.slice(0, 500)

  defp tap_usage({:ok, %Attempt{} = attempt} = result, %Scope{} = scope) do
    _ignored = Usage.record_llm_attempt(scope, attempt)
    result
  end

  defp tap_usage(result, _scope), do: result
end
