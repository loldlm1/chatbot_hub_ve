defmodule ChatbotHubVe.LLM.ProviderPathEvents do
  @moduledoc """
  Captures short-lived provider path outcomes for route quality auditing.

  Rows intentionally contain only operational metadata. They never store raw
  prompts, raw model output, hidden reasoning, provider bodies, or credentials.
  """

  import Ecto.Query

  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.ProviderPathEvent
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  @terminal_statuses ~w(succeeded failed retrying)
  @max_metadata_string_chars 300
  @max_metadata_list_items 12
  @max_metadata_map_keys 32

  @request_flag_keys ~w(
    structured_output_requested
    structured_output_strict
    structured_output_schema_name
    response_format_sent
    structured_outputs_sent
    tools_sent
    tool_choice_sent
    tool_choice_value
    parallel_tool_calls_sent
    provider_require_parameters
    reasoning_enabled
    reasoning_effort
    reasoning_format
    reasoning_exclude
    reasoning_policy
    retry_policy
    retry_attempt
    response_retry_decision
    ordered_route_index
    ordered_route_count
    route_retry_index
    route_retry_budget
    ordered_route_exhausted
    ordered_route_fallback_reason
    terminal_failure_reason
    native_tool_orchestration
    native_tool_round
    native_tool_names
    native_tool_status
    tool_chain_evidence_status
    tool_loop_conclusion_present
    final_tool_choice_none_sent
  )

  @metadata_keys ~w(
    finish_reason
    choice_count
    message_content_type
    message_content_length
    message_reasoning_type
    message_reasoning_length
    message_reasoning_details_count
    message_refusal_present
    response_parse_error
    response_body_type
    response_top_level_keys
    message_keys
    provider_usage_total_tokens
    strict_schema_failure_category
    total_tokens
    wall_elapsed_ms
    provider_elapsed_ms
    output_tokens_per_second
    provider_output_tokens_per_second
    llm_response_retry_budget
    llm_response_retry_remaining
  )

  @doc """
  Captures provider path events for a terminal attempt.
  """
  def capture_from_attempt(%Scope{} = scope, %Attempt{} = attempt) do
    with :ok <- ensure_attempt_tenant(scope, attempt),
         true <- terminal_attempt?(attempt) do
      attempt
      |> event_attrs(scope)
      |> insert_events()
    else
      false -> {:ok, []}
      {:error, _reason} = error -> error
    end
  end

  @doc """
  Lists safe provider path events for the given tenant-scoped attempts.
  """
  def list_for_attempts(%Scope{} = scope, attempt_ids) when is_list(attempt_ids) do
    ids =
      attempt_ids
      |> Enum.filter(&is_integer/1)
      |> Enum.uniq()

    if ids == [] do
      []
    else
      ProviderPathEvent
      |> where([event], event.tenant_id == ^scope.tenant_id)
      |> where([event], event.llm_attempt_id in ^ids)
      |> order_by([event], asc: event.llm_attempt_id, asc: event.source_index, asc: event.id)
      |> Repo.all()
      |> Enum.map(&safe_event/1)
    end
  end

  @doc """
  Returns recent provider-path aggregate rows for a tenant.
  """
  def recent_statistics(%Scope{} = scope, opts \\ []) do
    since =
      Keyword.get_lazy(opts, :since, fn -> DateTime.add(DateTime.utc_now(:second), -7, :day) end)

    limit = Keyword.get(opts, :limit, 20)

    ProviderPathEvent
    |> where([event], event.tenant_id == ^scope.tenant_id)
    |> where([event], event.inserted_at >= ^since)
    |> filter_statistics(opts)
    |> group_by([event], [
      event.workflow_phase,
      event.route_id,
      event.provider,
      event.requested_model,
      event.openrouter_provider_name,
      event.path_status,
      event.failure_category
    ])
    |> select([event], %{
      workflow_phase: event.workflow_phase,
      route_id: event.route_id,
      provider: event.provider,
      requested_model: event.requested_model,
      openrouter_provider_name: event.openrouter_provider_name,
      path_status: event.path_status,
      failure_category: event.failure_category,
      count: count(event.id),
      total_attempts: count(event.id),
      retry_count:
        fragment("sum(CASE WHEN ? = 'retrying' THEN 1 ELSE 0 END)", event.attempt_status),
      average_latency_ms: avg(event.latency_ms),
      max_latency_ms: max(event.latency_ms),
      input_tokens: coalesce(sum(event.input_tokens), 0),
      output_tokens: coalesce(sum(event.output_tokens), 0),
      estimated_cost_micros: coalesce(sum(event.estimated_cost_micros), 0),
      failed_estimated_cost_micros:
        fragment(
          "coalesce(sum(CASE WHEN ? = 'failed' OR ? IN ('failed', 'retrying') THEN ? ELSE 0 END), 0)",
          event.path_status,
          event.attempt_status,
          event.estimated_cost_micros
        )
    })
    |> order_by([event], desc: count(event.id))
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&normalize_statistics_row/1)
  end

  @doc """
  Deletes expired detailed provider path events.
  """
  def prune_expired(opts \\ []) do
    cutoff = Keyword.get(opts, :cutoff, DateTime.utc_now(:second))

    query =
      ProviderPathEvent
      |> where([event], event.expires_at <= ^cutoff)
      |> maybe_scope_tenant(Keyword.get(opts, :tenant_id))

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      {count, _rows} = Repo.delete_all(query)
      {:ok, count}
    end
  end

  defp event_attrs(%Attempt{} = attempt, %Scope{} = scope) do
    metadata = attempt.metadata || %{}
    provider_rows = openrouter_provider_rows(metadata)
    base = base_attrs(scope, attempt, metadata)

    provider_rows
    |> Enum.with_index()
    |> Enum.map(fn {row, index} ->
      base
      |> Map.merge(openrouter_attrs(row))
      |> Map.put(:metadata, event_metadata(metadata, attempt, row))
      |> Map.put(:source_index, index)
      |> Map.put(:path_status, path_status(row, attempt))
    end)
  end

  defp base_attrs(%Scope{} = scope, %Attempt{} = attempt, metadata) do
    %{
      tenant_id: scope.tenant_id,
      chat_session_id: attempt.chat_session_id,
      user_message_id: attempt.user_message_id,
      llm_attempt_id: attempt.id,
      workflow_phase: safe_string(metadata["workflow_phase"] || "unknown", 80),
      provider: safe_string(attempt.provider || "unknown", 80),
      requested_model:
        safe_string(metadata["requested_model"] || attempt.model || "unknown", 160),
      response_model: safe_string(metadata["response_model"] || attempt.model, 160),
      route_id: safe_string(metadata["route_id"], 220),
      route_candidate_id: safe_string(metadata["route_candidate_id"], 220),
      route_candidate_role: safe_string(metadata["route_candidate_role"], 80),
      provider_strategy:
        safe_string(
          metadata["route_candidate_provider_strategy"] || metadata["provider_strategy"],
          120
        ),
      attempt_status: attempt.status,
      failure_category: safe_string(metadata["failure_category"], 120),
      error_type: safe_string(attempt.error_type, 80),
      contract_failure: safe_string(metadata["contract_failure"], 160),
      latency_ms: nonnegative_integer(attempt.latency_ms),
      input_tokens: nonnegative_integer(attempt.input_tokens),
      output_tokens: nonnegative_integer(attempt.output_tokens),
      estimated_cost_micros: nonnegative_integer(attempt.estimated_cost_micros),
      request_flags: safe_take(metadata, @request_flag_keys),
      metadata: %{},
      expires_at: expires_at()
    }
  end

  defp openrouter_provider_rows(metadata) when is_map(metadata) do
    metadata
    |> get_in(["openrouter", "providers"])
    |> case do
      providers when is_list(providers) and providers != [] ->
        providers
        |> Enum.filter(&is_map/1)
        |> Enum.take(@max_metadata_list_items)
        |> case do
          [] -> [%{}]
          rows -> rows
        end

      _other ->
        [%{}]
    end
  end

  defp openrouter_provider_rows(_metadata), do: [%{}]

  defp openrouter_attrs(provider_row) when is_map(provider_row) do
    %{
      openrouter_provider_name: safe_string(provider_row["provider_name"], 160),
      openrouter_endpoint_id: safe_string(provider_row["endpoint_id"] || provider_row["id"], 160),
      openrouter_model_permaslug: safe_string(provider_row["model_permaslug"], 220),
      openrouter_status: status_integer(provider_row["status"])
    }
  end

  defp path_status(provider_row, %Attempt{} = attempt) when is_map(provider_row) do
    case status_integer(provider_row["status"]) do
      status when is_integer(status) and status >= 200 and status < 300 -> "succeeded"
      status when is_integer(status) and status >= 400 -> "failed"
      _status -> attempt_status_path(attempt.status)
    end
  end

  defp attempt_status_path("succeeded"), do: "succeeded"
  defp attempt_status_path(status) when status in ["failed", "retrying"], do: "unknown"
  defp attempt_status_path(_status), do: "unknown"

  defp insert_events(attrs_list) do
    attrs_list
    |> Enum.reduce_while({:ok, []}, fn attrs, {:ok, events} ->
      changeset = ProviderPathEvent.create_changeset(%ProviderPathEvent{}, attrs)

      case Repo.insert(changeset,
             on_conflict:
               {:replace_all_except,
                [
                  :id,
                  :tenant_id,
                  :chat_session_id,
                  :user_message_id,
                  :llm_attempt_id,
                  :inserted_at
                ]},
             conflict_target: [:llm_attempt_id, :source_index]
           ) do
        {:ok, event} -> {:cont, {:ok, events ++ [event]}}
        {:error, _changeset} = error -> {:halt, error}
      end
    end)
  end

  defp safe_event(%ProviderPathEvent{} = event) do
    %{
      id: event.id,
      llm_attempt_id: event.llm_attempt_id,
      source_index: event.source_index,
      workflow_phase: event.workflow_phase,
      provider: event.provider,
      requested_model: event.requested_model,
      response_model: event.response_model,
      route_id: event.route_id,
      route_candidate_id: event.route_candidate_id,
      route_candidate_role: event.route_candidate_role,
      provider_strategy: event.provider_strategy,
      openrouter_provider_name: event.openrouter_provider_name,
      openrouter_endpoint_id: event.openrouter_endpoint_id,
      openrouter_model_permaslug: event.openrouter_model_permaslug,
      openrouter_status: event.openrouter_status,
      attempt_status: event.attempt_status,
      path_status: event.path_status,
      failure_category: event.failure_category,
      error_type: event.error_type,
      contract_failure: event.contract_failure,
      latency_ms: event.latency_ms,
      input_tokens: event.input_tokens,
      output_tokens: event.output_tokens,
      estimated_cost_micros: event.estimated_cost_micros,
      request_flags: event.request_flags || %{},
      metadata: event.metadata || %{},
      expires_at: event.expires_at,
      inserted_at: event.inserted_at
    }
  end

  defp normalize_statistics_row(row) do
    %{
      row
      | average_latency_ms: decimal_to_integer(row.average_latency_ms),
        retry_count: decimal_to_integer(row.retry_count),
        input_tokens: decimal_to_integer(row.input_tokens),
        output_tokens: decimal_to_integer(row.output_tokens),
        estimated_cost_micros: decimal_to_integer(row.estimated_cost_micros),
        failed_estimated_cost_micros: decimal_to_integer(row.failed_estimated_cost_micros)
    }
  end

  defp filter_statistics(query, opts) do
    Enum.reduce(opts, query, fn
      {:provider, provider}, query when is_binary(provider) and provider != "" ->
        where(query, [event], event.provider == ^provider)

      {:requested_model, model}, query when is_binary(model) and model != "" ->
        where(query, [event], event.requested_model == ^model)

      {:workflow_phase, phase}, query when is_binary(phase) and phase != "" ->
        where(query, [event], event.workflow_phase == ^phase)

      {:path_status, status}, query when is_binary(status) and status != "" ->
        where(query, [event], event.path_status == ^status)

      {_key, _value}, query ->
        query
    end)
  end

  defp event_metadata(metadata, %Attempt{} = attempt, provider_row) when is_map(metadata) do
    provider_elapsed_ms = provider_elapsed_ms(provider_row)
    wall_elapsed_ms = nonnegative_integer(attempt.latency_ms)

    metadata
    |> safe_take(@metadata_keys)
    |> maybe_put_safe("wall_elapsed_ms", wall_elapsed_ms)
    |> maybe_put_safe("provider_elapsed_ms", provider_elapsed_ms)
    |> maybe_put_safe(
      "output_tokens_per_second",
      tokens_per_second(attempt.output_tokens, wall_elapsed_ms)
    )
    |> maybe_put_safe(
      "provider_output_tokens_per_second",
      tokens_per_second(attempt.output_tokens, provider_elapsed_ms)
    )
    |> maybe_put_safe(
      "provider_correlation",
      safe_provider_correlation(metadata["provider_correlation"])
    )
    |> maybe_put_safe("provider_response_count", provider_response_count(metadata))
  end

  defp event_metadata(_metadata, _attempt, _provider_row), do: %{}

  defp provider_response_count(metadata) when is_map(metadata) do
    case get_in(metadata, ["openrouter", "providers"]) do
      providers when is_list(providers) -> length(providers)
      _other -> nil
    end
  end

  defp safe_provider_correlation(correlation) when is_map(correlation) do
    correlation
    |> Map.take([
      "http_status",
      "received",
      "body_id",
      "generation_id",
      "hub_elapsed_ms",
      "configured_timeout_ms",
      "transport_reason"
    ])
    |> safe_map()
  end

  defp safe_provider_correlation(_correlation), do: nil

  defp provider_elapsed_ms(provider_row) when is_map(provider_row) do
    provider_row["latency"]
    |> nonnegative_number()
    |> normalize_ms()
  end

  defp provider_elapsed_ms(_provider_row), do: nil

  defp tokens_per_second(tokens, elapsed_ms) when is_integer(tokens) and tokens > 0 do
    case normalize_ms(elapsed_ms) do
      ms when is_integer(ms) and ms > 0 ->
        Float.round(tokens * 1_000 / ms, 2)

      _value ->
        nil
    end
  end

  defp tokens_per_second(_tokens, _elapsed_ms), do: nil

  defp safe_take(map, keys) when is_map(map) do
    keys
    |> Enum.reduce(%{}, fn key, acc ->
      maybe_put_safe(acc, key, Map.get(map, key))
    end)
  end

  defp maybe_put_safe(map, _key, value) when value in [nil, "", [], %{}], do: map
  defp maybe_put_safe(map, key, value), do: Map.put(map, key, safe_value(value))

  defp safe_map(map) when is_map(map) do
    map
    |> Enum.take(@max_metadata_map_keys)
    |> Map.new(fn {key, value} ->
      {safe_string(key, 120), safe_value(value)}
    end)
  end

  defp safe_value(value) when is_binary(value),
    do: String.slice(value, 0, @max_metadata_string_chars)

  defp safe_value(value) when is_integer(value) or is_float(value) or is_boolean(value), do: value
  defp safe_value(nil), do: nil

  defp safe_value(value) when is_list(value),
    do: value |> Enum.take(@max_metadata_list_items) |> Enum.map(&safe_value/1)

  defp safe_value(value) when is_map(value), do: safe_map(value)
  defp safe_value(value), do: value |> inspect() |> String.slice(0, @max_metadata_string_chars)

  defp safe_string(nil, _max), do: nil
  defp safe_string(value, max), do: value |> to_string() |> String.slice(0, max)

  defp status_integer(value) when is_integer(value), do: value

  defp status_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> nil
    end
  end

  defp status_integer(_value), do: nil

  defp nonnegative_integer(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(_value), do: nil

  defp nonnegative_number(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative_number(value) when is_float(value) and value >= 0, do: value

  defp nonnegative_number(value) when is_binary(value) do
    case Float.parse(value) do
      {number, ""} when number >= 0 -> number
      _other -> nil
    end
  end

  defp nonnegative_number(_value), do: nil

  defp normalize_ms(value) when is_integer(value) and value >= 0, do: value
  defp normalize_ms(value) when is_float(value) and value >= 0, do: round(value)
  defp normalize_ms(_value), do: nil

  defp decimal_to_integer(nil), do: nil

  defp decimal_to_integer(%Decimal{} = decimal),
    do: decimal |> Decimal.round(0) |> Decimal.to_integer()

  defp decimal_to_integer(value) when is_float(value), do: round(value)
  defp decimal_to_integer(value) when is_integer(value), do: value
  defp decimal_to_integer(_value), do: nil

  defp terminal_attempt?(%Attempt{status: status}), do: status in @terminal_statuses

  defp ensure_attempt_tenant(%Scope{} = scope, %Attempt{} = attempt) do
    if attempt.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp expires_at do
    days =
      :chatbot_hub_ve
      |> Application.get_env(:retention, [])
      |> Keyword.get(:provider_path_event_retention_days, 7)

    DateTime.add(DateTime.utc_now(:second), days, :day)
  end

  defp maybe_scope_tenant(query, tenant_id) when is_integer(tenant_id),
    do: where(query, [event], event.tenant_id == ^tenant_id)

  defp maybe_scope_tenant(query, _tenant_id), do: query
end
