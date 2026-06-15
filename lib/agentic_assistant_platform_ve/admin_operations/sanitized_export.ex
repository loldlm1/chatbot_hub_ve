defmodule AgenticAssistantPlatformVe.AdminOperations.SanitizedExport do
  @moduledoc """
  Versioned, tenant-scoped builders for admin diagnostic JSON and analytics CSV.

  The builders project explicit allowlists, reject prohibited key/value
  patterns, enforce structural and byte limits, and never persist export
  content.
  """

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAudit
  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.LLM.BudgetPolicy
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage.Analytics
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Widget.Settings, as: WidgetSettings

  @contract "agentic_assistant_platform_ve_admin_export"
  @version 1
  @maximum_rows 100
  @maximum_depth 8
  @maximum_bytes 262_144
  @maximum_string_chars 2_000

  @prohibited_keys MapSet.new(~w(
    authorization body content cookie credential error_message hidden_reasoning
    message password prompt provider_request provider_response raw reasoning
    secret set-cookie transcript
  ))
  @csv_headers ~w(
    date attempts succeeded failed input_tokens output_tokens
    estimated_cost_micros provider_actual_cost_micros provider_failures
    workflow_failures recovered_capability_gaps user_visible_turn_failures
    retry_economics_stops
  )

  @type result :: %{
          content: binary(),
          content_type: String.t(),
          filename: String.t(),
          filters_hash: String.t(),
          kind: String.t(),
          row_count: non_neg_integer(),
          scope: String.t()
        }

  @spec session(Scope.t(), term(), keyword()) :: {:ok, result()} | {:error, atom()}
  def session(%Scope{} = scope, session_id, opts \\ []) do
    with {:ok, workspace} <- AdminOperations.session_workspace(scope, session_id),
         document <- session_document(scope, workspace, now(opts)),
         {:ok, content, row_count} <- encode_json(document) do
      {:ok,
       result(
         "session",
         scope,
         content,
         json_filename(scope, "session", workspace.session.id, now(opts)),
         "application/json; charset=utf-8",
         row_count,
         filters_hash(%{})
       )}
    end
  end

  @spec turn(Scope.t(), term(), keyword()) :: {:ok, result()} | {:error, atom()}
  def turn(%Scope{} = scope, turn_id, opts \\ []) do
    with {:ok, workspace} <- AdminOperations.turn_workspace(scope, turn_id),
         document <- turn_document(scope, workspace, now(opts)),
         {:ok, content, row_count} <- encode_json(document) do
      {:ok,
       result(
         "turn",
         scope,
         content,
         json_filename(scope, "turn", workspace.turn.id, now(opts)),
         "application/json; charset=utf-8",
         row_count,
         filters_hash(%{})
       )}
    end
  end

  @spec attempt(Scope.t(), term(), keyword()) :: {:ok, result()} | {:error, atom()}
  def attempt(%Scope{} = scope, attempt_id, opts \\ []) do
    with {:ok, audit} <- LLMAttemptAudit.get(scope, attempt_id),
         document <- attempt_document(scope, audit, now(opts)),
         {:ok, content, row_count} <- encode_json(document) do
      {:ok,
       result(
         "attempt",
         scope,
         content,
         json_filename(scope, "attempt", audit.attempt.id, now(opts)),
         "application/json; charset=utf-8",
         row_count,
         filters_hash(%{})
       )}
    end
  end

  @spec analytics(Scope.t(), Filters.t(), keyword()) :: {:ok, result()} | {:error, atom()}
  def analytics(%Scope{} = scope, %Filters{} = filters, opts \\ []) do
    with :ok <- enforce_filter_date_cap(filters),
         analytics <- Analytics.tenant(scope, filters),
         rows <- Enum.map(analytics.trends, &analytics_row/1),
         :ok <- enforce_date_cap(analytics.window),
         {:ok, content, row_count} <- encode_csv(@csv_headers, rows) do
      {:ok,
       result(
         "analytics",
         scope,
         content,
         csv_filename(scope, analytics.window, now(opts)),
         "text/csv; charset=utf-8",
         row_count,
         filters |> Filters.to_query_params() |> filters_hash()
       )}
    end
  end

  @doc false
  def encode_document(document), do: encode_json(document)

  @doc false
  def encode_csv(headers, rows) when is_list(headers) and is_list(rows) do
    with :ok <- enforce_row_cap(rows),
         :ok <- validate_csv_rows(headers, rows) do
      content =
        [headers | Enum.map(rows, &Enum.map(headers, fn header -> Map.get(&1, header) end))]
        |> Enum.map_join("\r\n", &csv_line/1)
        |> Kernel.<>("\r\n")

      if byte_size(content) <= @maximum_bytes do
        {:ok, content, length(rows)}
      else
        {:error, :byte_limit_exceeded}
      end
    end
  end

  @spec filters_hash(map()) :: String.t()
  def filters_hash(filters) when is_map(filters) do
    filters
    |> Enum.map(fn {key, value} -> {to_string(key), to_string(value)} end)
    |> Enum.sort()
    |> URI.encode_query()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  def maximum_rows, do: @maximum_rows
  def maximum_depth, do: @maximum_depth
  def maximum_bytes, do: @maximum_bytes

  defp session_document(scope, workspace, generated_at) do
    document(scope, "session", generated_at, %{
      "session" => take(workspace.session, [:id, :status, :origin, :inserted_at, :last_seen_at]),
      "summary" =>
        take(workspace.overview, [
          :outcome,
          :total_turns,
          :provider_requests,
          :total_tokens,
          :estimated_cost_micros,
          :average_latency_ms,
          :provider_attempt_failures,
          :failed_attempts,
          :workflow_step_failures,
          :runtime_worker_failures,
          :backend_watchdog_timeouts,
          :cancelled_turns,
          :user_visible_turn_failures,
          :failure_categories,
          :runtime_diagnostic_count,
          :outcome_reason
        ]),
      "diagnosis" => diagnosis(workspace.primary_diagnosis),
      "context_pressure" => context_pressure_export(workspace.context_pressure),
      "provider_spend" => provider_spend_export(workspace.provider_spend),
      "turns" =>
        Enum.map(workspace.turns, fn turn ->
          take(turn, [
            :id,
            :status,
            :public_status,
            :retry_count,
            :error_type,
            :started_at,
            :completed_at
          ])
        end)
    })
  end

  defp turn_document(scope, workspace, generated_at) do
    document(scope, "turn", generated_at, %{
      "turn" =>
        take(workspace.turn, [
          :id,
          :status,
          :public_status,
          :retry_count,
          :error_type,
          :inserted_at,
          :started_at,
          :deadline_at,
          :completed_at
        ]),
      "session" => take(workspace.session, [:id, :status, :origin, :last_seen_at]),
      "summary" =>
        take(workspace.summary, [
          :outcome,
          :provider_requests,
          :input_tokens,
          :output_tokens,
          :total_tokens,
          :estimated_cost_micros,
          :provider_attempt_failures,
          :failed_attempts,
          :workflow_step_failures,
          :runtime_worker_failures,
          :backend_watchdog_timeouts,
          :cancelled_turns,
          :user_visible_turn_failures,
          :workflow_events,
          :strict_schema_events,
          :tool_call_events,
          :runtime_diagnostic_count,
          :outcome_reason
        ]),
      "diagnosis" => diagnosis(workspace.primary_diagnosis),
      "context_pressure" => context_pressure_export(workspace.context_pressure),
      "provider_spend" => provider_spend_export(workspace.provider_spend),
      "timeline" => Enum.map(workspace.timeline, &timeline_export_row/1)
    })
  end

  defp attempt_document(scope, audit, generated_at) do
    document(scope, "attempt", generated_at, %{
      "attempt" =>
        take(audit.attempt, [
          :id,
          :attempt_number,
          :status,
          :workflow_phase,
          :provider,
          :model,
          :reasoning_enabled,
          :reasoning_effort,
          :reasoning_format,
          :reasoning_exclude,
          :reasoning_policy,
          :inserted_at,
          :updated_at
        ]),
      "session" => take(audit.session, [:id, :status, :origin, :inserted_at, :last_seen_at]),
      "turn" => take(audit.turn, [:id, :status, :public_status, :retry_count, :completed_at]),
      "outcome" => export_value(audit.summary.outcome),
      "mode" => export_value(audit.summary.mode),
      "route" =>
        take(audit.summary.route, [
          :route_id,
          :candidate_id,
          :candidate_role,
          :candidate_index,
          :provider_strategy,
          :ordered_route_index,
          :ordered_route_count
        ]),
      "retry" =>
        take(audit.summary.retry, [
          :route_retry_index,
          :route_retry_budget,
          :response_retry_budget,
          :response_retry_remaining,
          :decision,
          :exhausted,
          :fallback_reason,
          :terminal_reason
        ]),
      "healing" =>
        take(audit.summary.healing, [
          :recovered?,
          :recovery_state,
          :sibling_attempt_count,
          :succeeded_after?
        ]),
      "usage" =>
        take(audit.summary.usage, [
          :input_tokens,
          :output_tokens,
          :total_tokens,
          :usage_source,
          :estimated_cost_micros,
          :provider_actual_cost_micros,
          :provider_actual_cost_unit,
          :reasoning_tokens,
          :cached_tokens,
          :cache_write_tokens
        ]),
      "timings" =>
        take(audit.summary.timings, [
          :wall_elapsed_ms,
          :provider_elapsed_ms,
          :fallback_latency_ms,
          :output_tokens_per_second,
          :provider_output_tokens_per_second
        ]),
      "diagnosis" => diagnosis(audit.diagnosis),
      "provider_spend" => provider_spend_export(audit.provider_spend),
      "provider_path" => Enum.map(audit.provider_path.events, &provider_path_export_row/1),
      "siblings" => Enum.map(audit.sibling_attempts, &sibling_export_row/1),
      "evidence_counts" => audit.raw_safe_metadata.counts
    })
  end

  defp document(scope, kind, generated_at, resource) do
    %{
      "contract" => @contract,
      "version" => @version,
      "generated_at" => generated_at,
      "kind" => kind,
      "tenant" => %{"public_id" => scope.tenant_public_id},
      "runtime_settings" => runtime_settings(scope, generated_at),
      "resource" => resource
    }
  end

  defp runtime_settings(%Scope{} = scope, generated_at) do
    settings = Widget.get_settings(scope)
    date = DateTime.to_date(generated_at)

    %{
      "live_llm_daily_attempt_limit" => live_llm_daily_attempt_limit(settings),
      "live_llm_daily_attempt_scope" => WidgetSettings.live_llm_daily_attempt_limit_scope(),
      "live_llm_daily_attempt_window" => "utc_day",
      "live_llm_daily_attempt_counted_on_generated_day" =>
        BudgetPolicy.daily_openrouter_attempts(scope, date),
      "live_llm_daily_attempt_note" => WidgetSettings.live_llm_daily_attempt_limit_help()
    }
  end

  defp live_llm_daily_attempt_limit(%WidgetSettings{} = settings),
    do: settings.live_llm_daily_attempt_limit

  defp live_llm_daily_attempt_limit(_settings), do: nil

  defp timeline_export_row(row) do
    %{
      "index" => row.index,
      "kind" => export_value(row.kind),
      "phase" => row.phase,
      "status" => row.status,
      "mode" => export_value(row.mode),
      "attempt_id" => row.attempt_id,
      "route" => row.route_id,
      "provider" => row.provider,
      "model" => row.model,
      "diagnosis" => diagnosis_category(row.diagnosis),
      "failure_category" => row.failure_category,
      "failure_subcategory" => row.failure_subcategory,
      "retry_economics" => row.retry_economics,
      "retry_decision" => row.retry_decision,
      "recovery" => export_value(row.recovery_state),
      "safe_evidence" => export_value(row.safe_evidence || %{}),
      "total_tokens" => row.tokens || 0,
      "estimated_cost_micros" => row.estimated_cost_micros || 0,
      "wall_time_ms" => row.wall_elapsed_ms || row.latency_ms,
      "provider_time_ms" => row.provider_elapsed_ms,
      "occurred_at" => row.inserted_at
    }
  end

  defp provider_path_export_row(row) do
    take(row, [
      :index,
      :status,
      :provider,
      :requested_model,
      :response_model,
      :endpoint_id,
      :route_id,
      :failure_category,
      :error_type,
      :contract_failure,
      :latency_ms,
      :estimated_cost_micros,
      :inserted_at
    ])
  end

  defp sibling_export_row(row) do
    %{
      "id" => row.id,
      "attempt_number" => row.attempt_number,
      "phase" => row.workflow_phase,
      "provider" => row.provider,
      "model" => row.model,
      "route" => row.route_id,
      "status" => row.status,
      "diagnosis" => diagnosis_category(row.diagnosis),
      "total_tokens" => row.total_tokens,
      "estimated_cost_micros" => row.estimated_cost_micros,
      "provider_actual_cost_micros" => row.provider_actual_cost_micros,
      "wall_time_ms" => row.wall_time_ms,
      "provider_time_ms" => row.provider_time_ms,
      "occurred_at" => row.inserted_at
    }
  end

  defp diagnosis(nil), do: nil

  defp diagnosis(value) do
    %{
      "version" => value.version,
      "rule" => export_value(value.rule_id),
      "category" => value.category,
      "label" => value.label,
      "severity" => export_value(value.severity),
      "recovery" => export_value(value.recovery_state),
      "summary" => value.summary,
      "next_action" => %{
        "title" => value.next_action.title,
        "guidance" => value.next_action.message
      },
      "evidence" => value.evidence
    }
  end

  defp diagnosis_category(%{category: category}), do: category
  defp diagnosis_category(category) when is_binary(category), do: category
  defp diagnosis_category(_diagnosis), do: nil

  defp analytics_row(row) do
    %{
      "date" => row.date,
      "attempts" => row.attempts,
      "succeeded" => row.succeeded,
      "failed" => row.failed,
      "input_tokens" => row.input_tokens,
      "output_tokens" => row.output_tokens,
      "estimated_cost_micros" => row.estimated_cost_micros,
      "provider_actual_cost_micros" => row.provider_actual_cost_micros,
      "provider_failures" => Map.get(row, :provider_failures, 0),
      "workflow_failures" => Map.get(row, :workflow_failures, 0),
      "recovered_capability_gaps" => Map.get(row, :recovered_capability_gaps, 0),
      "user_visible_turn_failures" => Map.get(row, :user_visible_turn_failures, 0),
      "retry_economics_stops" => Map.get(row, :retry_economics_stops, 0)
    }
  end

  defp context_pressure_export(context) do
    take(context, [
      :state,
      :source,
      :source_label,
      :manifest_count,
      :budget_mode,
      :retained_context_tokens,
      :input_token_estimate,
      :before_window_tokens,
      :compaction_threshold_tokens,
      :hard_cap_tokens,
      :pressure_percent,
      :hard_cap_percent,
      :unavailable_reason
    ])
    |> Map.put(
      "omitted_estimate_tokens",
      export_value(Map.get(context, :omitted_token_estimate))
    )
  end

  defp provider_spend_export(spend) do
    take(spend, [
      :state,
      :attempt_count,
      :failed_attempt_count,
      :succeeded_attempt_count,
      :total_provider_tokens,
      :total_input_tokens,
      :total_output_tokens,
      :failed_provider_tokens,
      :estimated_cost_micros,
      :failed_estimated_cost_micros,
      :provider_actual_cost_micros,
      :failed_provider_actual_cost_micros,
      :cost_basis,
      :phase_spend,
      :most_expensive_turn
    ])
    |> Map.put(
      "failed_spend_share_percent",
      export_value(Map.get(spend, :failed_token_share_percent))
    )
  end

  defp encode_json(document) do
    with :ok <- validate_structure(document),
         sanitized <-
           JSONSanitizer.sanitize(document,
             max_string_chars: @maximum_string_chars,
             max_list_items: @maximum_rows,
             max_map_keys: @maximum_rows
           ),
         {:ok, content} <- Jason.encode(sanitized, pretty: true),
         true <- byte_size(content) + 1 <= @maximum_bytes do
      {:ok, content <> "\n", row_count(document)}
    else
      false -> {:error, :byte_limit_exceeded}
      {:error, _reason} = error -> error
    end
  end

  defp validate_structure(document) do
    with :ok <- enforce_depth(document, 0),
         :ok <- enforce_row_count(document),
         :ok <- reject_prohibited(document) do
      :ok
    end
  end

  defp enforce_depth(_value, depth) when depth > @maximum_depth,
    do: {:error, :nesting_limit_exceeded}

  defp enforce_depth(%DateTime{}, _depth), do: :ok
  defp enforce_depth(%NaiveDateTime{}, _depth), do: :ok
  defp enforce_depth(%Date{}, _depth), do: :ok
  defp enforce_depth(%Decimal{}, _depth), do: :ok

  defp enforce_depth(%{} = map, depth) do
    Enum.reduce_while(map, :ok, fn {_key, value}, :ok ->
      case enforce_depth(value, depth + 1) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp enforce_depth(values, depth) when is_list(values) do
    Enum.reduce_while(values, :ok, fn value, :ok ->
      case enforce_depth(value, depth + 1) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp enforce_depth(_value, _depth), do: :ok

  defp enforce_row_count(document) do
    if row_count(document) <= @maximum_rows,
      do: :ok,
      else: {:error, :row_limit_exceeded}
  end

  defp enforce_row_cap(rows) do
    if length(rows) <= @maximum_rows,
      do: :ok,
      else: {:error, :row_limit_exceeded}
  end

  defp row_count(%DateTime{}), do: 0
  defp row_count(%NaiveDateTime{}), do: 0
  defp row_count(%Date{}), do: 0
  defp row_count(%Decimal{}), do: 0

  defp row_count(value) when is_list(value) do
    length(value) + Enum.reduce(value, 0, &(row_count(&1) + &2))
  end

  defp row_count(%{} = value),
    do: Enum.reduce(value, 0, fn {_key, row}, acc -> row_count(row) + acc end)

  defp row_count(_value), do: 0

  defp reject_prohibited(%DateTime{}), do: :ok
  defp reject_prohibited(%NaiveDateTime{}), do: :ok
  defp reject_prohibited(%Date{}), do: :ok
  defp reject_prohibited(%Decimal{}), do: :ok

  defp reject_prohibited(%{} = map) do
    Enum.reduce_while(map, :ok, fn {key, value}, :ok ->
      normalized = key |> to_string() |> String.downcase()

      cond do
        prohibited_key?(normalized) ->
          {:halt, {:error, :prohibited_key}}

        true ->
          case reject_prohibited(value) do
            :ok -> {:cont, :ok}
            error -> {:halt, error}
          end
      end
    end)
  end

  defp reject_prohibited(values) when is_list(values) do
    Enum.reduce_while(values, :ok, fn value, :ok ->
      case reject_prohibited(value) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp reject_prohibited(value) when is_binary(value) do
    if prohibited_value?(value),
      do: {:error, :prohibited_value},
      else: :ok
  end

  defp reject_prohibited(_value), do: :ok

  defp prohibited_key?(key) do
    key in @prohibited_keys or
      (JSONSanitizer.sensitive_key?(key) and
         key not in [
           "input_tokens",
           "output_tokens",
           "total_tokens",
           "reasoning_tokens",
           "cached_tokens"
         ])
  end

  defp prohibited_value?(value) do
    Regex.match?(~r/\bBearer\s+[A-Za-z0-9._~+\/=-]{8,}/i, value) or
      Regex.match?(~r/\baapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/i, value) or
      Regex.match?(~r/-----BEGIN [A-Z ]*PRIVATE KEY-----/, value) or
      Regex.match?(~r/\b(?:api[_-]?key|password|secret|token)\s*[:=]\s*\S+/i, value)
  end

  defp validate_csv_rows(headers, rows) do
    Enum.reduce_while(rows, :ok, fn row, :ok ->
      values = Enum.map(headers, &Map.get(row, &1))

      case reject_prohibited(values) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp csv_line(values), do: Enum.map_join(values, ",", &csv_cell/1)

  defp csv_cell(%Decimal{} = value), do: value |> Decimal.to_string(:normal) |> csv_cell()
  defp csv_cell(%Date{} = value), do: value |> Date.to_iso8601() |> csv_cell()
  defp csv_cell(%DateTime{} = value), do: value |> DateTime.to_iso8601() |> csv_cell()
  defp csv_cell(nil), do: ""
  defp csv_cell(value) when is_integer(value), do: Integer.to_string(value)

  defp csv_cell(value) do
    value =
      value
      |> to_string()
      |> String.replace("\0", "")
      |> escape_formula()

    "\"" <> String.replace(value, "\"", "\"\"") <> "\""
  end

  defp escape_formula(value) do
    if Regex.match?(~r/^[\s]*[=+\-@]/, value), do: "'" <> value, else: value
  end

  defp enforce_date_cap(%{days: days}) when days in 1..31, do: :ok
  defp enforce_date_cap(_window), do: {:error, :date_limit_exceeded}

  defp enforce_filter_date_cap(%Filters{} = filters) do
    days = Date.diff(filters.date_to, filters.date_from) + 1
    if days in 1..31, do: :ok, else: {:error, :date_limit_exceeded}
  end

  defp take(nil, _keys), do: nil

  defp take(map, keys) when is_map(map) do
    Map.new(keys, fn key -> {Atom.to_string(key), export_value(Map.get(map, key))} end)
  end

  defp export_value(nil), do: nil
  defp export_value(%DateTime{} = value), do: value
  defp export_value(%NaiveDateTime{} = value), do: value
  defp export_value(%Date{} = value), do: value
  defp export_value(%Decimal{} = value), do: value
  defp export_value(value) when is_boolean(value), do: value
  defp export_value(value) when is_atom(value), do: Atom.to_string(value)
  defp export_value(values) when is_list(values), do: Enum.map(values, &export_value/1)

  defp export_value(%{} = value) do
    Map.new(value, fn {key, inner_value} -> {to_string(key), export_value(inner_value)} end)
  end

  defp export_value(value), do: value

  defp result(kind, scope, content, filename, content_type, row_count, filters_hash) do
    %{
      kind: kind,
      scope: scope.tenant_public_id,
      content: content,
      filename: filename,
      content_type: content_type,
      row_count: row_count,
      filters_hash: filters_hash
    }
  end

  defp json_filename(scope, kind, resource_id, now) do
    "agentic-assistant-platform-ve-#{safe_filename(scope.tenant_public_id)}-#{kind}-#{safe_filename(resource_id)}-#{date_stamp(now)}.json"
  end

  defp csv_filename(scope, window, now) do
    "agentic-assistant-platform-ve-#{safe_filename(scope.tenant_public_id)}-analytics-#{window.date_from}-to-#{window.date_to}-#{date_stamp(now)}.csv"
  end

  defp safe_filename(value) do
    value
    |> to_string()
    |> String.replace(~r/[^A-Za-z0-9_-]+/, "-")
    |> String.trim("-")
    |> String.slice(0, 80)
  end

  defp date_stamp(%DateTime{} = now), do: now |> DateTime.to_date() |> Date.to_iso8601()

  defp now(opts), do: Keyword.get(opts, :now, DateTime.utc_now(:second))
end
