defmodule AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempts do
  @moduledoc """
  Tenant-scoped helper context for AgentMemory reasoning attempt audit records.

  Attempts record safe hashes, provider metadata, structured sanitized output,
  provenance, and retention metadata. They intentionally do not persist raw
  prompts, raw provider requests, or raw provider responses.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentMemory.Store
  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error, as: LLMError
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @default_retention_days 30
  @sensitive_exact_keys ~w(
    authorization
    bearer
    token
  )

  @sensitive_key_fragments ~w(
    api_key
    body
    credential
    header
    messages
    password
    prompt
    raw
    request
    response
    secret
    transcript
  )

  @safe_metadata_keys MapSet.new(~w(
    attempt_plan_version
    attempt_runtime_attempt_count
    attempt_runtime_decision
    attempt_runtime_index
    attempt_runtime_status
    attempt_type
    candidate_route_ids
    execution_mode
    failure
    failure_category
    fallback
    fallback_from_route_id
    fallback_reason
    input_message_count
    input_token_estimate
    llm_response_retry_budget
    llm_response_retry_remaining
    max_output_tokens
    model
    output_tokens
    phase_retry_index
    provider
    requested_model
    requested_provider
    response_format_sent
    response_retry_decision
    retry_policy
    route_candidate_id
    route_candidate_index
    route_candidate_models
    route_candidate_role
    route_fallback
    route_id
    route_ids
    route_retry_index
    schema_hash
    schema_name
    schema_version
    selected_model
    selected_provider
    status
    structured_output_schema_name
    structured_output_strict
    structured_outputs_sent
    task
    terminal_failure_reason
    tool_choice_sent
    tool_choice_value
    tools_enabled
    tools_sent
    workflow_phase
  ))

  def create_started(%Scope{} = scope, %MemorySession{} = memory_session, attrs) do
    attrs = Map.new(attrs)
    metadata = safe_metadata(fetch_attr(attrs, :metadata, %{}))

    attrs =
      %{
        attempt_type: fetch_attr(attrs, :attempt_type, "memory_derivation"),
        status: "started",
        schema_name: fetch_attr(attrs, :schema_name, MemoryDerivationContract.schema_name()),
        schema_version:
          fetch_attr(attrs, :schema_version, MemoryDerivationContract.schema_version()),
        schema_hash: fetch_attr(attrs, :schema_hash, MemoryDerivationContract.schema_hash()),
        retention_policy: fetch_attr(attrs, :retention_policy, "audit_30d"),
        expires_at: fetch_attr(attrs, :expires_at, default_expires_at()),
        metadata: metadata
      }
      |> Map.merge(Map.drop(attrs, [:metadata, "metadata"]))

    Store.create_reasoning_attempt(scope, memory_session, attrs)
  end

  def mark_succeeded(
        %Scope{} = scope,
        %ReasoningAttempt{} = attempt,
        %Response{} = response,
        %{} = sanitized_output,
        attrs \\ %{}
      ) do
    with :ok <- ensure_attempt(scope, attempt) do
      attrs = Map.new(attrs)
      metadata = merged_metadata(attempt.metadata, fetch_attr(attrs, :metadata, %{}))

      update_attrs =
        %{
          status: "succeeded",
          provider: response.provider,
          model: response.model,
          sanitized_output: sanitized_output,
          output_hash: hash(sanitized_output),
          input_tokens: response.usage.input_tokens,
          output_tokens: response.usage.output_tokens,
          latency_ms: response.latency_ms,
          error_type: nil,
          error_message: nil,
          metadata: metadata
        }

      attempt
      |> ReasoningAttempt.changeset(update_attrs)
      |> Repo.update()
    end
  end

  def mark_failed(
        %Scope{} = scope,
        %ReasoningAttempt{} = attempt,
        %LLMError{} = error,
        attrs \\ %{}
      ) do
    with :ok <- ensure_attempt(scope, attempt) do
      attrs = Map.new(attrs)

      update_attrs = %{
        status: "failed",
        error_type: Atom.to_string(error.type),
        error_message: LLMError.sanitize_message(error.message),
        metadata:
          merged_metadata(
            attempt.metadata,
            error.metadata
            |> Map.merge(fetch_attr(attrs, :metadata, %{}))
            |> Map.merge(%{
              "retryable" => error.retryable,
              "failure_category" => LLMError.failure_category(error)
            })
          )
      }

      attempt
      |> ReasoningAttempt.changeset(update_attrs)
      |> Repo.update()
    end
  end

  def mark_skipped(%Scope{} = scope, %ReasoningAttempt{} = attempt, reason)
      when is_binary(reason) do
    with :ok <- ensure_attempt(scope, attempt) do
      update_attrs = %{
        status: "skipped",
        metadata: merged_metadata(attempt.metadata, %{"skip_reason" => reason})
      }

      attempt
      |> ReasoningAttempt.changeset(update_attrs)
      |> Repo.update()
    end
  end

  def list_for_session(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    with :ok <- ensure_memory_session(scope, memory_session) do
      ReasoningAttempt
      |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
      |> where([attempt], attempt.agent_memory_session_id == ^memory_session.id)
      |> where([attempt], attempt.expires_at > ^DateTime.utc_now(:second))
      |> maybe_filter(:attempt_type, Keyword.get(opts, :attempt_type))
      |> maybe_filter(:status, Keyword.get(opts, :status))
      |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
      |> limit(^limit_option(opts))
      |> Repo.all()
    end
  end

  def hash(value) do
    value
    |> Jason.encode!()
    |> then(fn encoded -> :crypto.hash(:sha256, encoded) end)
  end

  def safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      key = key |> to_string() |> String.slice(0, 120)

      if sensitive_key?(key) do
        acc
      else
        Map.put(acc, key, safe_metadata_value(value, [key]))
      end
    end)
  end

  def safe_metadata(_metadata), do: %{}

  defp safe_metadata_value(%{} = value, path) do
    value
    |> Enum.reduce(%{}, fn {key, nested_value}, acc ->
      key = key |> to_string() |> String.slice(0, 120)

      if sensitive_key?(key) do
        acc
      else
        Map.put(acc, key, safe_metadata_value(nested_value, [key | path]))
      end
    end)
  end

  defp safe_metadata_value(values, path) when is_list(values) do
    values
    |> Enum.take(50)
    |> Enum.map(&safe_metadata_value(&1, path))
  end

  defp safe_metadata_value(value, path) when is_binary(value) do
    value
    |> JSONSanitizer.redact_string(path)
    |> String.slice(0, 500)
  end

  defp safe_metadata_value(value, _path)
       when is_boolean(value) or is_integer(value) or is_float(value),
       do: value

  defp safe_metadata_value(nil, _path), do: nil
  defp safe_metadata_value(value, _path), do: value |> inspect() |> String.slice(0, 500)

  defp sensitive_key?(key) do
    normalized = String.downcase(key)

    normalized not in @safe_metadata_keys and
      (JSONSanitizer.hidden_reasoning_key?(normalized) or
         normalized == "reasoning" or
         normalized in @sensitive_exact_keys or
         String.ends_with?(normalized, "_token") or
         Enum.any?(@sensitive_key_fragments, &String.contains?(normalized, &1)))
  end

  defp merged_metadata(current_metadata, metadata) do
    current_metadata
    |> safe_metadata()
    |> Map.merge(safe_metadata(metadata))
  end

  defp ensure_attempt(%Scope{} = scope, %ReasoningAttempt{} = attempt) do
    if Repo.exists?(
         from(a in ReasoningAttempt,
           where:
             a.id == ^attempt.id and a.tenant_id == ^scope.tenant_id and
               a.expires_at > ^DateTime.utc_now(:second)
         ),
         log: false
       ), do: :ok, else: {:error, :not_found}
  end

  defp ensure_memory_session(%Scope{} = scope, %MemorySession{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp maybe_filter(query, _field, nil), do: query

  defp maybe_filter(query, field, value) do
    where(query, [record], field(record, ^field) == ^value)
  end

  defp limit_option(opts) do
    case Keyword.get(opts, :limit, 50) do
      value when is_integer(value) and value > 0 and value <= 200 -> value
      _value -> 50
    end
  end

  defp fetch_attr(attrs, key, default) do
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))
  end

  defp default_expires_at do
    DateTime.add(DateTime.utc_now(:second), retention_days(), :day)
  end

  defp retention_days do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:derivation, [])
    |> Keyword.get(:retention_days, @default_retention_days)
  end
end
