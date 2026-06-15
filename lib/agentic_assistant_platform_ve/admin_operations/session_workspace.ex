defmodule AgenticAssistantPlatformVe.AdminOperations.SessionWorkspace do
  @moduledoc """
  Presentation-safe session investigation workspace.

  The workspace is a read-time projection over the tenant-scoped session audit.
  It keeps the browser contract bounded and explicit: recent redacted context,
  retention labels, turn navigation, memory/runtime summaries, and raw-safe
  metadata only.
  """

  alias AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAudit

  @redacted_context_limit 10
  @read_window_limit 80

  defstruct [
    :session,
    :overview,
    :primary_diagnosis,
    :turns,
    :redacted_context,
    :memory_runtime,
    :context_pressure,
    :provider_spend,
    :safe_metadata,
    :retention
  ]

  @type t :: %__MODULE__{}

  @spec from_audit(map(), keyword()) :: t()
  def from_audit(audit, opts \\ []) when is_map(audit) and is_list(opts) do
    retention = retention()
    redacted_context = redacted_context(Map.get(audit, :transcript, []), retention)

    %__MODULE__{
      session: Map.fetch!(audit, :session),
      overview: overview(audit, redacted_context),
      primary_diagnosis: Map.get(audit, :primary_diagnosis),
      turns: turns(audit),
      redacted_context: redacted_context,
      memory_runtime: memory_runtime(audit),
      context_pressure: context_pressure(audit),
      provider_spend: LLMAttemptAudit.provider_spend_summary(Map.get(audit, :attempts, [])),
      safe_metadata: safe_metadata(audit, retention),
      retention: retention
    }
  end

  defp overview(audit, redacted_context) do
    analytics = Map.get(audit, :analytics, %{})
    attempts = Map.get(audit, :attempts, [])
    turns = Map.get(audit, :turns, [])
    workflow_steps = Map.get(audit, :workflow_steps, [])
    runtime_diagnostics = Map.get(audit, :runtime_diagnostics, [])
    failure_summary = Map.get(audit, :failure_summary, %{})
    failed_attempts = Map.get(analytics, :failed_attempts, 0) || 0
    workflow_step_failures = Enum.count(workflow_steps, &(&1.status == "failed"))
    runtime_worker_failures = Enum.count(runtime_diagnostics, &runtime_worker_failure?/1)
    backend_watchdog_timeouts = Enum.count(runtime_diagnostics, &backend_watchdog_timeout?/1)
    cancelled_turns = Enum.count(turns, &(&1.status == "cancelled"))
    user_visible_turn_failures = Enum.count(turns, &(&1.status == "failed"))
    input_tokens = Map.get(analytics, :input_tokens, 0) || 0
    output_tokens = Map.get(analytics, :output_tokens, 0) || 0

    %{
      outcome: outcome(audit),
      outcome_reason:
        outcome_reason(%{
          primary_diagnosis: Map.get(audit, :primary_diagnosis),
          provider_attempt_failures: failed_attempts,
          workflow_step_failures: workflow_step_failures,
          runtime_worker_failures: runtime_worker_failures,
          backend_watchdog_timeouts: backend_watchdog_timeouts,
          user_visible_turn_failures: user_visible_turn_failures,
          runtime_diagnostic_count: length(runtime_diagnostics)
        }),
      total_turns: Map.get(analytics, :total_turns, 0) || 0,
      provider_requests:
        Map.get(analytics, :provider_requests, length(attempts)) || length(attempts),
      total_tokens: input_tokens + output_tokens,
      estimated_cost_micros: Map.get(analytics, :estimated_cost_micros, 0) || 0,
      average_latency_ms: Map.get(analytics, :average_latency_ms),
      provider_attempt_failures: failed_attempts,
      failed_attempts: failed_attempts,
      workflow_step_failures: workflow_step_failures,
      runtime_worker_failures: runtime_worker_failures,
      backend_watchdog_timeouts: backend_watchdog_timeouts,
      cancelled_turns: cancelled_turns,
      user_visible_turn_failures: user_visible_turn_failures,
      failure_categories: map_size(failure_summary),
      runtime_diagnostic_count: length(runtime_diagnostics),
      rendered_context_count: length(redacted_context.messages),
      unsupported_product_answers: Map.get(analytics, :unsupported_product_answers, 0) || 0,
      recommendation_card_uses: Map.get(analytics, :recommendation_card_uses, 0) || 0,
      turns_to_first_useful_answer: Map.get(analytics, :turns_to_first_useful_answer)
    }
  end

  defp outcome(audit) do
    analytics = Map.get(audit, :analytics, %{})

    cond do
      Map.get(audit, :primary_diagnosis) -> :needs_review
      Map.get(analytics, :failed_attempts, 0) > 0 -> :needs_review
      Map.get(audit, :runtime_diagnostics, []) != [] -> :needs_review
      Map.get(analytics, :total_turns, 0) == 0 -> :empty
      true -> :ready
    end
  end

  defp outcome_reason(%{primary_diagnosis: %{category: category}}) when is_binary(category),
    do: category

  defp outcome_reason(%{backend_watchdog_timeouts: count}) when count > 0,
    do: "backend_watchdog_timeout"

  defp outcome_reason(%{runtime_worker_failures: count}) when count > 0,
    do: "runtime_worker_crash"

  defp outcome_reason(%{workflow_step_failures: count}) when count > 0,
    do: "workflow_step_failed"

  defp outcome_reason(%{user_visible_turn_failures: count}) when count > 0,
    do: "user_visible_turn_failed"

  defp outcome_reason(%{provider_attempt_failures: count}) when count > 0,
    do: "provider_attempt_failed"

  defp outcome_reason(%{runtime_diagnostic_count: count}) when count > 0,
    do: "runtime_diagnostic_present"

  defp outcome_reason(_counts), do: nil

  defp turns(audit) do
    audit
    |> Map.get(:turns, [])
    |> Enum.map(fn turn ->
      %{
        id: turn.id,
        status: turn.status,
        public_status: turn.public_status,
        retry_count: turn.retry_count,
        error_type: turn.error_type,
        user_preview: turn.user_preview,
        assistant_preview: turn.assistant_preview,
        started_at: turn.started_at || turn.inserted_at,
        completed_at: turn.completed_at,
        evidence_level: :summary
      }
    end)
  end

  defp redacted_context(messages, retention) do
    selected =
      messages
      |> List.wrap()
      |> Enum.take(-@redacted_context_limit)

    %{
      messages: selected,
      rendered_count: length(selected),
      rendered_limit: @redacted_context_limit,
      read_window_limit: @read_window_limit,
      full_transcript_exported?: false,
      redaction_policy: retention.redaction_policy,
      retention_policy: retention.transcript_retention_policy,
      copy:
        "Showing the last #{@redacted_context_limit} retained redacted messages from a bounded #{@read_window_limit}-message read window."
    }
  end

  defp memory_runtime(audit) do
    memory = Map.get(audit, :memory)
    context_audit = Map.get(audit, :context_audit, %{})
    context_budget = Map.get(audit, :context_budget, %{})

    %{
      memory_available?: is_map(memory),
      memory_counts: memory_counts(memory),
      current_summary: Map.get(audit, :current_summary),
      summary_count: length(Map.get(audit, :summaries, [])),
      runtime_diagnostics: Map.get(audit, :runtime_diagnostics, []),
      runtime_failure_summary: Map.get(audit, :runtime_failure_summary, %{}),
      context_budget: context_budget,
      context_audit: context_audit,
      context_pressure: context_pressure(audit),
      retained_message_count: Map.get(context_audit, :retained_message_count, 0) || 0,
      retained_transcript_tokens: Map.get(context_audit, :retained_transcript_tokens, 0) || 0,
      budget_mode: Map.get(context_budget, :budget_mode)
    }
  end

  defp memory_counts(%{counts: counts}) when is_map(counts), do: counts
  defp memory_counts(_memory), do: %{summaries: 0, peer_cards: 0, observations: 0, conclusions: 0}

  defp runtime_worker_failure?(%{origin: "platform_runtime_job", state: state})
       when state in ["discarded", "retryable"],
       do: true

  defp runtime_worker_failure?(_diagnostic), do: false

  defp backend_watchdog_timeout?(%{diagnosis: %{category: "backend_watchdog_timeout"}}),
    do: true

  defp backend_watchdog_timeout?(%{
         failure_category: "backend_turn_deadline",
         timeout_layer: "backend_watchdog"
       }),
       do: true

  defp backend_watchdog_timeout?(_diagnostic), do: false

  defp safe_metadata(audit, retention) do
    session = Map.get(audit, :session, %{})

    %{
      session: %{
        id: Map.get(session, :id),
        status: Map.get(session, :status),
        origin: Map.get(session, :origin),
        inserted_at: Map.get(session, :inserted_at),
        last_seen_at: Map.get(session, :last_seen_at),
        metadata: Map.get(session, :metadata, %{})
      },
      retention: retention,
      analytics:
        Map.take(Map.get(audit, :analytics, %{}), [
          :total_turns,
          :total_messages,
          :provider_requests,
          :input_tokens,
          :output_tokens,
          :estimated_cost_micros,
          :average_latency_ms,
          :provider_attempt_failures,
          :failed_attempts,
          :workflow_step_failures,
          :runtime_worker_failures,
          :backend_watchdog_timeouts,
          :cancelled_turns,
          :user_visible_turn_failures,
          :runtime_diagnostic_count,
          :outcome_reason,
          :unsupported_product_answers,
          :recommendation_card_uses,
          :turns_to_first_useful_answer
        ]),
      context_pressure: context_pressure(audit),
      provider_spend: LLMAttemptAudit.provider_spend_summary(Map.get(audit, :attempts, [])),
      evidence_levels: %{
        redacted_context: :diagnostics,
        memory_runtime: :diagnostics,
        raw_safe_metadata: :raw_safe
      }
    }
  end

  defp retention do
    %{
      redaction_policy: "content_redacted",
      transcript_retention_policy: "bounded_recent_messages",
      rendered_message_limit: @redacted_context_limit,
      read_window_limit: @read_window_limit,
      summaries: "rolling_30d",
      prompt_manifests: "safe_structure_only",
      raw_prompts_available?: false,
      raw_provider_payloads_available?: false
    }
  end

  defp context_pressure(audit) do
    context_budget = Map.get(audit, :context_budget, %{}) || %{}

    retained_tokens = integer_or_nil(Map.get(context_budget, :total_input_tokens_estimate))
    compaction_threshold = integer_or_nil(Map.get(context_budget, :session_compaction_min_tokens))
    hard_cap = integer_or_nil(Map.get(context_budget, :hard_input_cap_tokens))
    budget_mode = Map.get(context_budget, :budget_mode) || session_budget_mode(audit)

    cond do
      retained_tokens == nil ->
        unknown_context_pressure("No safe session context-budget estimate is available.")

      compaction_threshold == nil ->
        %{
          state: :unknown,
          source: :session_context_budget,
          source_label: "Session context estimate",
          manifest_count: 0,
          budget_mode: budget_mode || "unknown",
          retained_context_tokens: retained_tokens,
          input_token_estimate: retained_tokens,
          before_window_tokens: nil,
          omitted_token_estimate: nil,
          compaction_threshold_tokens: nil,
          hard_cap_tokens: hard_cap,
          pressure_percent: nil,
          hard_cap_percent: percent(retained_tokens, hard_cap),
          unavailable_reason: "Compaction threshold is unavailable for this session."
        }

      true ->
        %{
          state: context_pressure_state(retained_tokens, compaction_threshold),
          source: :session_context_budget,
          source_label: "Session context estimate",
          manifest_count: 0,
          budget_mode: budget_mode || "unknown",
          retained_context_tokens: retained_tokens,
          input_token_estimate: retained_tokens,
          before_window_tokens: nil,
          omitted_token_estimate: nil,
          compaction_threshold_tokens: compaction_threshold,
          hard_cap_tokens: hard_cap,
          pressure_percent: percent(retained_tokens, compaction_threshold),
          hard_cap_percent: percent(retained_tokens, hard_cap),
          unavailable_reason: nil
        }
    end
  end

  defp unknown_context_pressure(reason) do
    %{
      state: :unknown,
      source: :unavailable,
      source_label: "Context pressure unavailable",
      manifest_count: 0,
      budget_mode: "unknown",
      retained_context_tokens: nil,
      input_token_estimate: nil,
      before_window_tokens: nil,
      omitted_token_estimate: nil,
      compaction_threshold_tokens: nil,
      hard_cap_tokens: nil,
      pressure_percent: nil,
      hard_cap_percent: nil,
      unavailable_reason: reason
    }
  end

  defp session_budget_mode(audit) do
    audit
    |> Map.get(:session, %{})
    |> Map.get(:metadata, %{})
    |> metadata_value("prompt_budget_mode")
  end

  defp context_pressure_state(_tokens, nil), do: :unknown
  defp context_pressure_state(nil, _threshold), do: :unknown

  defp context_pressure_state(tokens, threshold) when tokens >= threshold, do: :compaction_due
  defp context_pressure_state(tokens, threshold) when tokens >= threshold * 0.8, do: :watch
  defp context_pressure_state(_tokens, _threshold), do: :healthy

  defp percent(nil, _denominator), do: nil
  defp percent(_numerator, nil), do: nil
  defp percent(_numerator, 0), do: nil
  defp percent(numerator, denominator), do: min(100, round(numerator * 100 / denominator))

  defp integer_or_nil(nil), do: nil
  defp integer_or_nil(""), do: nil
  defp integer_or_nil(value) when is_integer(value) and value >= 0, do: value

  defp integer_or_nil(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer >= 0 -> integer
      _other -> nil
    end
  end

  defp integer_or_nil(_value), do: nil

  defp metadata_value(map, key) when is_map(map),
    do: Map.get(map, key) || Map.get(map, to_string(key))

  defp metadata_value(_map, _key), do: nil
end
