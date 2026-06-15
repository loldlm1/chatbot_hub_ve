defmodule AgenticAssistantPlatformVe.AdminOperations.TurnWorkspace do
  @moduledoc """
  Presentation-safe turn investigation workspace.

  Normalizes workflow steps, attempts, retry/fallback evidence, strict-schema
  and native-tool modes, timings, costs, manifests, diagnosis, and raw-safe
  metadata into a deterministic timeline.
  """

  alias AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAudit
  alias AgenticAssistantPlatformVe.AdminOperations.PromptEvidence
  alias AgenticAssistantPlatformVe.LLM.PromptBudget

  @context_limit 24

  defstruct [
    :turn,
    :session,
    :summary,
    :primary_diagnosis,
    :timeline,
    :diagnostics,
    :redacted_context,
    :assistant_response,
    :raw_safe_metadata,
    :context_pressure,
    :provider_spend,
    :evidence_levels
  ]

  @type t :: %__MODULE__{}

  @spec from_audit(map(), keyword()) :: t()
  def from_audit(audit, opts \\ []) when is_map(audit) and is_list(opts) do
    timeline = timeline(audit)

    %__MODULE__{
      turn: Map.fetch!(audit, :turn),
      session: Map.fetch!(audit, :session),
      summary: summary(audit, timeline),
      primary_diagnosis: Map.get(audit, :primary_diagnosis),
      timeline: timeline,
      diagnostics: diagnostics(audit),
      redacted_context: redacted_context(audit),
      assistant_response: Map.get(audit, :assistant_message),
      raw_safe_metadata: raw_safe_metadata(audit),
      context_pressure: context_pressure(audit),
      provider_spend:
        LLMAttemptAudit.provider_spend_summary(Map.get(audit, :attempts, []),
          turn_id: value(Map.get(audit, :turn, %{}), :id)
        ),
      evidence_levels: evidence_levels()
    }
  end

  defp summary(audit, timeline) do
    usage = Map.get(audit, :usage, %{})
    attempts = Map.get(audit, :attempts, [])
    workflow_steps = Map.get(audit, :workflow_steps, [])
    runtime_diagnostics = Map.get(audit, :runtime_diagnostics, [])
    turn = Map.get(audit, :turn, %{})
    failed_attempts = Enum.count(attempts, &(&1.status in ["failed", "retrying"]))
    workflow_step_failures = Enum.count(workflow_steps, &(&1.status == "failed"))
    runtime_worker_failures = Enum.count(runtime_diagnostics, &runtime_worker_failure?/1)
    backend_watchdog_timeouts = Enum.count(runtime_diagnostics, &backend_watchdog_timeout?/1)
    cancelled_turns = if Map.get(turn, :status) == "cancelled", do: 1, else: 0
    user_visible_turn_failures = if Map.get(turn, :status) == "failed", do: 1, else: 0
    input_tokens = Map.get(usage, :input_tokens, 0) || 0
    output_tokens = Map.get(usage, :output_tokens, 0) || 0

    %{
      outcome: outcome(audit, failed_attempts),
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
      provider_requests: Map.get(usage, :provider_requests, length(attempts)) || length(attempts),
      input_tokens: input_tokens,
      output_tokens: output_tokens,
      total_tokens: input_tokens + output_tokens,
      estimated_cost_micros: Map.get(usage, :estimated_cost_micros, 0) || 0,
      provider_attempt_failures: failed_attempts,
      failed_attempts: failed_attempts,
      workflow_step_failures: workflow_step_failures,
      runtime_worker_failures: runtime_worker_failures,
      backend_watchdog_timeouts: backend_watchdog_timeouts,
      cancelled_turns: cancelled_turns,
      user_visible_turn_failures: user_visible_turn_failures,
      workflow_events: length(timeline),
      strict_schema_events: Enum.count(timeline, &(&1.mode == :strict_schema)),
      tool_call_events: Enum.count(timeline, &(&1.mode == :tool_call)),
      runtime_diagnostic_count: length(runtime_diagnostics)
    }
  end

  defp outcome(audit, failed_attempts) do
    cond do
      Map.get(audit, :primary_diagnosis) -> :needs_review
      failed_attempts > 0 -> :needs_review
      Map.get(audit, :runtime_diagnostics, []) != [] -> :needs_review
      Map.get(audit, :assistant_message) -> :answered
      Map.get(Map.get(audit, :turn, %{}), :status) in ["queued", "running"] -> :active
      true -> :unknown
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

  defp timeline(audit) do
    attempts = Map.get(audit, :attempts, [])
    steps = Map.get(audit, :workflow_steps, [])
    attempt_by_id = Map.new(attempts, &{&1.id, &1})

    step_attempt_ids =
      steps
      |> Enum.map(&Map.get(&1, :attempt_id))
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    step_events =
      Enum.map(steps, fn step ->
        attempt = Map.get(attempt_by_id, Map.get(step, :attempt_id))
        step_event(step, attempt, audit)
      end)

    orphan_attempt_events =
      attempts
      |> Enum.reject(&MapSet.member?(step_attempt_ids, &1.id))
      |> Enum.map(&attempt_event(&1, audit))

    (step_events ++ orphan_attempt_events)
    |> Enum.sort_by(&{&1.sort_index, &1.inserted_at || DateTime.from_unix!(0), &1.id || 0})
    |> Enum.with_index(1)
    |> Enum.map(fn {event, index} -> Map.put(event, :index, index) end)
  end

  defp step_event(step, attempt, audit) do
    metadata = Map.get(step, :metadata, %{}) || %{}
    timeline_evidence = timeline_evidence(metadata, attempt)
    diagnosis = attempt && Map.get(attempt, :diagnosis)

    %{
      id: Map.get(step, :attempt_id) || {:step, value(step, :step_index), value(step, :stage)},
      kind: :workflow_step,
      sort_index: value(step, :step_index) || 0,
      stage: value(step, :stage),
      phase: phase(step, attempt),
      status: value(step, :status),
      title: step_title(step, attempt),
      detail: step_detail(metadata, attempt),
      mode: event_mode(step, attempt, audit),
      attempt_id: Map.get(step, :attempt_id),
      route_id: Map.get(step, :route_id) || value(attempt, :route_id),
      provider: Map.get(step, :provider) || value(attempt, :provider),
      model: Map.get(step, :model) || value(attempt, :model),
      diagnosis: diagnosis,
      failure_category: Map.get(timeline_evidence, :failure_category),
      failure_subcategory: Map.get(timeline_evidence, :failure_subcategory),
      retry_economics: Map.get(timeline_evidence, :retry_economics),
      retry_decision: Map.get(timeline_evidence, :retry_decision),
      recovery_state: diagnosis_recovery_state(diagnosis),
      safe_evidence: timeline_evidence,
      tokens: total_tokens(step),
      estimated_cost_micros: Map.get(step, :estimated_cost_micros),
      wall_elapsed_ms: value(attempt, :wall_elapsed_ms) || Map.get(step, :latency_ms),
      provider_elapsed_ms: value(attempt, :provider_elapsed_ms),
      latency_ms: Map.get(step, :latency_ms) || value(attempt, :latency_ms),
      inserted_at: Map.get(step, :inserted_at),
      evidence_level: :diagnostics
    }
  end

  defp attempt_event(attempt, audit) do
    timeline_evidence = timeline_evidence(%{}, attempt)
    diagnosis = Map.get(attempt, :diagnosis)

    %{
      id: value(attempt, :id),
      kind: :llm_attempt,
      sort_index: 10_000 + (value(attempt, :attempt_number) || 0),
      stage: "attempt",
      phase: value(attempt, :workflow_phase),
      status: value(attempt, :status),
      title: attempt_title(attempt),
      detail: attempt_detail(attempt),
      mode: event_mode(nil, attempt, audit),
      attempt_id: value(attempt, :id),
      route_id: value(attempt, :route_id),
      provider: value(attempt, :provider),
      model: value(attempt, :model),
      diagnosis: diagnosis,
      failure_category: Map.get(timeline_evidence, :failure_category),
      failure_subcategory: Map.get(timeline_evidence, :failure_subcategory),
      retry_economics: Map.get(timeline_evidence, :retry_economics),
      retry_decision: Map.get(timeline_evidence, :retry_decision),
      recovery_state: diagnosis_recovery_state(diagnosis),
      safe_evidence: timeline_evidence,
      tokens: total_tokens(attempt),
      estimated_cost_micros: value(attempt, :estimated_cost_micros),
      wall_elapsed_ms: Map.get(attempt, :wall_elapsed_ms) || value(attempt, :latency_ms),
      provider_elapsed_ms: Map.get(attempt, :provider_elapsed_ms),
      latency_ms: value(attempt, :latency_ms),
      inserted_at: value(attempt, :inserted_at),
      evidence_level: :diagnostics
    }
  end

  defp phase(step, nil), do: Map.get(step, :stage)

  defp phase(_step, attempt),
    do: value(attempt, :workflow_phase) || value(attempt, :workflow_contract)

  defp step_title(step, nil), do: "#{humanize(value(step, :stage))} step"

  defp step_title(step, attempt),
    do: "#{humanize(value(step, :stage))} step · attempt #{value(attempt, :id)}"

  defp step_detail(metadata, attempt) do
    [
      metadata["workflow_contract"],
      metadata["answer_kind"],
      metadata["final_effort"],
      metadata["completion_mode"],
      metadata["evidence_status"],
      metadata["contract_failure"],
      metadata["failure_category"],
      metadata["failure_subcategory"],
      metadata["retry_economics"],
      metadata["response_retry_decision"],
      metadata["reason"]
      | attempt_detail_values(attempt)
    ]
    |> first_joined()
  end

  defp attempt_title(attempt),
    do:
      "#{humanize(value(attempt, :workflow_phase) || "provider")} attempt #{value(attempt, :id)}"

  defp attempt_detail(attempt) do
    attempt
    |> attempt_detail_values()
    |> first_joined()
  end

  defp attempt_detail_values(nil), do: []

  defp attempt_detail_values(attempt) do
    [
      value(attempt, :route_id) || value(attempt, :provider),
      value(attempt, :contract_failure),
      value(attempt, :failure_category),
      value(attempt, :failure_subcategory),
      value(attempt, :retry_economics),
      value(attempt, :error_type),
      retry_decision(attempt)
    ]
  end

  defp event_mode(step, attempt, audit) do
    cond do
      tool_event?(step, attempt, audit) -> :tool_call
      strict_schema_event?(attempt) -> :strict_schema
      structured_event?(attempt) -> :structured_output
      retry_or_fallback_event?(attempt) -> :retry_or_fallback
      true -> :runtime
    end
  end

  defp tool_event?(step, attempt, audit) do
    step_stage = step && Map.get(step, :stage)
    phase = attempt && Map.get(attempt, :workflow_phase)

    contains_tool?(step_stage) or contains_tool?(phase) or
      truthy?(attempt && Map.get(attempt, :tools_sent)) or
      Enum.any?(
        Map.get(audit, :tool_loop_audits, []),
        &(&1.llm_attempt_id == value(attempt, :id))
      )
  end

  defp strict_schema_event?(nil), do: false
  defp strict_schema_event?(attempt), do: truthy?(Map.get(attempt, :structured_output_strict))

  defp structured_event?(nil), do: false

  defp structured_event?(attempt),
    do:
      truthy?(Map.get(attempt, :structured_output_requested)) or
        present?(Map.get(attempt, :contract_failure))

  defp retry_or_fallback_event?(nil), do: false

  defp retry_or_fallback_event?(attempt) do
    present?(Map.get(attempt, :response_retry_decision)) or
      truthy?(Map.get(attempt, :ordered_route_exhausted)) or
      present?(Map.get(attempt, :ordered_route_fallback_reason))
  end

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

  defp diagnostics(audit) do
    attempts = Map.get(audit, :attempts, [])

    %{
      retry_fallback:
        attempts
        |> Enum.filter(&retry_or_fallback_event?/1)
        |> Enum.map(&retry_fallback_summary/1),
      strict_schema:
        attempts
        |> Enum.filter(&structured_event?/1)
        |> Enum.map(&structured_summary/1),
      tool_calls: Map.get(audit, :tool_loop_audits, []),
      structured_outputs: Map.get(audit, :structured_output_audits, []),
      provider_path_events: Map.get(audit, :provider_path_events, []),
      runtime_diagnostics:
        audit
        |> Map.get(:runtime_diagnostics, [])
        |> Enum.map(&runtime_diagnostic_summary/1),
      prompt_manifests: audit |> Map.get(:context_manifests, []) |> PromptEvidence.list(),
      workflow_state_snapshots: Map.get(audit, :workflow_state_snapshots, []),
      retrieval_traces: Map.get(audit, :retrieval_traces, []),
      current_summary: Map.get(audit, :current_summary),
      rendered_grounding: Map.get(audit, :rendered_grounding, %{})
    }
  end

  defp retry_fallback_summary(attempt) do
    %{
      attempt_id: value(attempt, :id),
      candidate: route_candidate(attempt),
      decision: value(attempt, :response_retry_decision),
      retry_economics: value(attempt, :retry_economics),
      failure_subcategory: value(attempt, :failure_subcategory),
      same_route_retry: value(attempt, :same_route_retry),
      route_fallback: value(attempt, :route_fallback),
      exhausted: value(attempt, :ordered_route_exhausted),
      fallback_reason: value(attempt, :ordered_route_fallback_reason),
      terminal_reason: value(attempt, :terminal_failure_reason)
    }
  end

  defp structured_summary(attempt) do
    %{
      attempt_id: value(attempt, :id),
      strict: truthy?(value(attempt, :structured_output_strict)),
      requested: truthy?(value(attempt, :structured_output_requested)),
      schema: schema_label(attempt),
      contract_failure: value(attempt, :contract_failure),
      failure_subcategory: value(attempt, :failure_subcategory),
      retry_economics: value(attempt, :retry_economics),
      response_format_sent: value(attempt, :response_format_sent)
    }
  end

  defp runtime_diagnostic_summary(row) when is_map(row) do
    row
    |> Map.take([
      :origin,
      :turn_id,
      :worker,
      :job_id,
      :state,
      :attempt,
      :max_attempts,
      :error_type,
      :failure_category,
      :failure_subcategory,
      :retry_economics,
      :response_retry_decision,
      :timeout_layer,
      :stage,
      :inserted_at,
      :attempted_at
    ])
    |> Map.put(:diagnosis, diagnosis_summary(Map.get(row, :diagnosis)))
  end

  defp diagnosis_summary(%{category: category, label: label, severity: severity}),
    do: %{category: category, label: label, severity: severity}

  defp diagnosis_summary(_diagnosis), do: nil

  defp timeline_evidence(metadata, attempt) do
    %{
      failure_category:
        first_present([value(attempt, :failure_category), metadata["failure_category"]]),
      failure_subcategory:
        first_present([value(attempt, :failure_subcategory), metadata["failure_subcategory"]]),
      retry_economics:
        first_present([value(attempt, :retry_economics), metadata["retry_economics"]]),
      retry_decision:
        first_present([
          retry_decision(attempt),
          metadata["response_retry_decision"],
          metadata["ordered_route_fallback_reason"],
          metadata["terminal_failure_reason"]
        ]),
      contract_failure:
        first_present([value(attempt, :contract_failure), metadata["contract_failure"]]),
      capability_gap_category:
        first_present([
          value(attempt, :capability_gap_category),
          metadata["capability_gap_category"]
        ])
    }
    |> compact_map()
  end

  defp diagnosis_recovery_state(%{recovery_state: state}), do: state
  defp diagnosis_recovery_state(_diagnosis), do: nil

  defp redacted_context(audit) do
    messages = Map.get(audit, :context_messages, [])

    %{
      messages: messages,
      rendered_count: length(messages),
      rendered_limit: @context_limit,
      full_transcript_exported?: false,
      copy:
        "Showing up to #{@context_limit} redacted messages ending at this user turn. Later session messages are intentionally excluded."
    }
  end

  defp raw_safe_metadata(audit) do
    %{
      turn:
        Map.take(Map.get(audit, :turn, %{}), [
          :id,
          :status,
          :public_status,
          :retry_count,
          :error_type,
          :inserted_at,
          :started_at,
          :deadline_at,
          :completed_at,
          :metadata
        ]),
      session: Map.take(Map.get(audit, :session, %{}), [:id, :status, :origin, :last_seen_at]),
      usage: Map.get(audit, :usage, %{}),
      context_pressure: context_pressure(audit),
      provider_spend:
        LLMAttemptAudit.provider_spend_summary(Map.get(audit, :attempts, []),
          turn_id: value(Map.get(audit, :turn, %{}), :id)
        ),
      evidence_levels: evidence_levels(),
      attempt_count: length(Map.get(audit, :attempts, [])),
      workflow_step_count: length(Map.get(audit, :workflow_steps, [])),
      prompt_manifest_count: length(Map.get(audit, :context_manifests, [])),
      structured_output_count: length(Map.get(audit, :structured_output_audits, [])),
      tool_loop_count: length(Map.get(audit, :tool_loop_audits, []))
    }
  end

  defp evidence_levels do
    %{
      summary: "Outcome, counts, diagnosis, and high-level status.",
      diagnostics: "Allowlisted workflow, retry, route, memory, and provider-path metadata.",
      raw_safe: "Sanitized JSON structures only; no raw prompts or provider payloads."
    }
  end

  defp route_candidate(attempt) do
    [
      value(attempt, :route_candidate_role),
      value(attempt, :route_candidate_index),
      value(attempt, :route_candidate_provider_strategy)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> first_joined("/")
  end

  defp schema_label(attempt) do
    name = value(attempt, :structured_output_schema_name)
    sha = value(attempt, :structured_output_schema_sha256)

    cond do
      present?(name) and present?(sha) -> "#{name}@#{String.slice(sha, 0, 12)}"
      present?(name) -> name
      present?(sha) -> String.slice(sha, 0, 12)
      true -> nil
    end
  end

  defp retry_decision(attempt) do
    first_joined([
      value(attempt, :response_retry_decision),
      value(attempt, :ordered_route_fallback_reason),
      value(attempt, :terminal_failure_reason)
    ])
  end

  defp total_tokens(row),
    do: (Map.get(row, :input_tokens) || 0) + (Map.get(row, :output_tokens) || 0)

  defp first_present(values), do: Enum.find(values, &present?/1)

  defp compact_map(map) do
    map
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp first_joined(values, separator \\ " · ") do
    values
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> nil
      values -> Enum.join(values, separator)
    end
  end

  defp humanize(nil), do: "Unknown"

  defp humanize(value) do
    value
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp contains_tool?(value) when is_binary(value), do: String.contains?(value, "tool")
  defp contains_tool?(_value), do: false

  defp truthy?(value), do: value in [true, "true", 1, "1"]

  defp present?(value), do: value not in [nil, ""]

  defp value(nil, _key), do: nil
  defp value(map, key) when is_map(map), do: Map.get(map, key)

  defp context_pressure(audit) do
    manifests = audit |> Map.get(:context_manifests, []) |> PromptEvidence.list()

    case current_prompt_evidence(manifests) do
      nil ->
        unknown_context_pressure("No safe prompt manifest was captured for this turn.")

      evidence ->
        budget = Map.get(evidence, :budget, %{})
        budget_mode = prompt_budget_mode(audit, evidence)
        profile = prompt_budget_profile(budget_mode)

        retained_tokens =
          integer_or_nil(Map.get(budget, :after_window_tokens)) ||
            Map.get(budget, :input_token_estimate)

        hard_cap =
          integer_or_nil(Map.get(budget, :hard_input_cap_tokens)) ||
            profile_value(profile, :hard_input_cap_tokens)

        compaction_threshold = profile_value(profile, :session_compaction_min_tokens)

        %{
          state: context_pressure_state(retained_tokens, compaction_threshold),
          source: :prompt_manifest,
          source_label: "Latest prompt manifest",
          manifest_count: length(manifests),
          budget_mode: budget_mode || "unknown",
          retained_context_tokens: retained_tokens,
          input_token_estimate: Map.get(budget, :input_token_estimate),
          before_window_tokens: Map.get(budget, :before_window_tokens),
          omitted_token_estimate: Map.get(budget, :omitted_token_estimate),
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

  defp current_prompt_evidence([]), do: nil

  defp current_prompt_evidence(manifests) do
    Enum.max_by(manifests, fn evidence ->
      {
        evidence |> Map.get(:inserted_at) |> sortable_datetime(),
        evidence |> Map.get(:id) |> sortable_id()
      }
    end)
  end

  defp prompt_budget_mode(audit, evidence) do
    attempt_modes =
      audit
      |> Map.get(:attempts, [])
      |> Enum.map(&value(&1, :prompt_budget_mode))

    [
      audit |> Map.get(:turn, %{}) |> value(:metadata) |> metadata_value("prompt_budget_mode"),
      audit |> Map.get(:session, %{}) |> value(:metadata) |> metadata_value("prompt_budget_mode"),
      evidence |> Map.get(:raw_safe_metadata, %{}) |> get_in([:metadata, "prompt_budget_mode"]),
      evidence |> Map.get(:raw_safe_metadata, %{}) |> get_in([:metadata, "budget_mode"])
    ]
    |> Kernel.++(attempt_modes)
    |> Enum.find(&(&1 in ["8k", "16k", "32k"]))
  end

  defp prompt_budget_profile(mode) when mode in ["8k", "16k", "32k"],
    do: PromptBudget.new(mode: mode)

  defp prompt_budget_profile(_mode), do: nil

  defp profile_value(nil, _key), do: nil
  defp profile_value(profile, key), do: Map.get(profile, key)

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

  defp sortable_datetime(%DateTime{} = datetime), do: DateTime.to_unix(datetime, :microsecond)

  defp sortable_datetime(%NaiveDateTime{} = datetime),
    do: datetime |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(:microsecond)

  defp sortable_datetime(_datetime), do: 0

  defp sortable_id(id) when is_integer(id), do: id
  defp sortable_id(_id), do: 0
end
