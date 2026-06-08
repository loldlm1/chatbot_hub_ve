defmodule ChatbotHubVe.AdminOperations.FailureDiagnosis do
  @moduledoc """
  Deterministic, presentation-safe failure diagnosis derived from stored runtime evidence.

  Diagnoses are versioned and computed at read time. The result names only the
  safe evidence fields that matched; it never copies provider, prompt, message,
  error-message, or metadata values into operator guidance.
  """

  @version "failure_diagnosis_v1"

  @rule_order [
    :cancelled_or_superseded,
    :backend_watchdog_timeout,
    :runtime_worker_crash,
    :workflow_step_failed,
    :authorization_or_configuration,
    :grounding_validation,
    :tool_or_live_fact,
    :memory_or_context,
    :structured_contract,
    :provider_rate_limit,
    :provider_timeout,
    :provider_transport,
    :route_exhausted,
    :unknown
  ]

  @authorization_errors ~w(
    unauthorized
    payment_required
    configuration_error
    invalid_request
    budget_exceeded
    content_too_large
    safety_blocked
  )
  @transport_errors ~w(provider_error provider_unavailable temporary_unavailable capacity_limited)
  @timeout_values ~w(timeout provider_timeout receive_timeout transport_timeout provider_408)
  @cancelled_values ~w(stream_aborted client_cancelled cancelled superseded)
  @category_presentations %{
    "authorization_or_configuration" => %{
      label: "Authorization or configuration",
      summary:
        "The request was rejected before a normal provider response could complete. Review server-side provider access, route admission, request limits, and tenant configuration.",
      action_title: "Review server-side configuration",
      action:
        "Verify provider authorization, billing, route admission, request size, and tenant LLM settings. Do not expose or rotate credentials from this screen."
    },
    "provider_rate_limit" => %{
      label: "Provider rate limit",
      summary:
        "The provider declined the request because its current request or capacity allowance was exhausted.",
      action_title: "Compare retry and fallback behavior",
      action:
        "Review retry timing, ordered-route fallback, provider capacity, and the selected window before changing route order or limits."
    },
    "provider_timeout" => %{
      label: "Provider timeout",
      summary:
        "The provider path did not return a complete response within the recorded runtime deadline.",
      action_title: "Review path latency",
      action:
        "Compare provider latency, retry budget, route fallback, and neighboring attempts before changing timeout or routing policy."
    },
    "provider_transport" => %{
      label: "Provider transport failure",
      summary:
        "The provider path failed at the HTTP, network, availability, or capacity boundary.",
      action_title: "Inspect provider-path evidence",
      action:
        "Review the safe HTTP status, provider-path events, route candidate, and adjacent attempts to distinguish a transient outage from a route-specific issue."
    },
    "structured_contract" => %{
      label: "Structured response contract",
      summary:
        "The provider response did not satisfy the required structured-output or application contract.",
      action_title: "Review contract evidence",
      action:
        "Compare the workflow phase, strict-schema label, finish reason, retry decision, and sibling attempts. Treat readable but invalid provider prose as a contract failure."
    },
    "grounding_validation" => %{
      label: "Grounding validation",
      summary:
        "The generated result failed deterministic grounding or evidence-integrity validation.",
      action_title: "Review evidence support",
      action:
        "Inspect retrieval, selected-product, and grounding evidence. Change prompts or validators only after confirming the cited safe evidence cannot support the answer."
    },
    "route_exhausted" => %{
      label: "Route attempts exhausted",
      summary:
        "The runtime reached a terminal route decision without a later successful attempt.",
      action_title: "Review route coverage",
      action:
        "Inspect candidate order, admission, retry budget, and terminal failure evidence before adding or reordering routes."
    },
    "tool_or_live_fact" => %{
      label: "Tool or live-fact workflow",
      summary:
        "A tool-call, tool-loop, or live-fact workflow contract did not complete successfully.",
      action_title: "Review tool workflow evidence",
      action:
        "Inspect the workflow phase, tool-loop audit, safe tool result counts, and provider path. Keep the e-commerce contract read-only."
    },
    "memory_or_context" => %{
      label: "Memory or context workflow",
      summary:
        "A context assembly, compaction, memory derivation, or memory validation step failed.",
      action_title: "Review bounded context evidence",
      action:
        "Inspect prompt-budget, context-manifest, compaction, and AgentMemory audit evidence without loading raw transcripts or provider payloads."
    },
    "cancelled_or_superseded" => %{
      label: "Cancelled or superseded",
      summary:
        "The attempt ended because the client, workflow, or a newer operation cancelled or superseded it.",
      action_title: "Confirm expected cancellation",
      action:
        "Check adjacent turn and attempt timing. Investigate only when cancellation was unexpected or repeatedly prevents completion."
    },
    "backend_watchdog_timeout" => %{
      label: "Backend watchdog timeout",
      summary:
        "The Hub backend deadline failed the shopper-visible turn after the workflow stayed queued or running too long.",
      action_title: "Review workflow duration",
      action:
        "Compare the turn deadline, workflow steps, runtime jobs, and provider attempts. Increase deadlines only after confirming the workflow cannot be made faster or checkpointed."
    },
    "runtime_worker_crash" => %{
      label: "Runtime worker crash",
      summary:
        "A Hub runtime worker row was retryable or discarded before the shopper-visible turn completed normally.",
      action_title: "Inspect runtime job evidence",
      action:
        "Review worker, state, job id, turn id, and bounded error type. Fix the runtime exception path before changing provider routing or retry budgets."
    },
    "workflow_step_failed" => %{
      label: "Workflow step failed",
      summary:
        "A durable workflow step recorded a failure independent of whether the provider attempt itself failed.",
      action_title: "Inspect workflow step evidence",
      action:
        "Review the workflow stage, linked attempt, and safe failure category. Confirm whether the failure happened before provider I/O, during contract validation, or after a successful provider response."
    },
    "unknown" => %{
      label: "Unknown failure",
      summary:
        "A failure was recorded, but the available safe evidence is not specific enough for a deterministic diagnosis.",
      action_title: "Collect safe evidence",
      action:
        "Review the attempt audit, workflow steps, provider-path events, and neighboring attempts. Do not infer health from missing evidence."
    }
  }

  @enforce_keys [
    :version,
    :rule_id,
    :category,
    :label,
    :severity,
    :recovery_state,
    :summary,
    :next_action,
    :evidence
  ]
  defstruct [
    :version,
    :rule_id,
    :category,
    :label,
    :severity,
    :recovery_state,
    :summary,
    :next_action,
    evidence: []
  ]

  @type t :: %__MODULE__{
          version: String.t(),
          rule_id: atom(),
          category: String.t(),
          label: String.t(),
          severity: :critical | :warning | :info,
          recovery_state: :recovered | :unrecovered | :unknown,
          summary: String.t(),
          next_action: %{title: String.t(), message: String.t()},
          evidence: [String.t()]
        }

  @spec version() :: String.t()
  def version, do: @version

  @spec rule_order() :: [atom()]
  def rule_order, do: @rule_order

  @spec diagnose(map(), keyword()) :: t() | nil
  def diagnose(evidence, opts \\ [])

  def diagnose(evidence, opts) when is_map(evidence) and is_list(opts) do
    evidence = normalize(evidence)
    recovery_state = recovery_state(evidence, opts)

    if failure_evidence?(evidence) do
      {rule_id, category} = classify(evidence, recovery_state)
      presentation = Map.fetch!(@category_presentations, category)

      %__MODULE__{
        version: @version,
        rule_id: rule_id,
        category: category,
        label: presentation.label,
        severity: severity(category, recovery_state),
        recovery_state: recovery_state,
        summary: recovery_summary(presentation.summary, recovery_state),
        next_action: %{title: presentation.action_title, message: presentation.action},
        evidence: evidence_references(evidence, opts)
      }
    end
  end

  def diagnose(_evidence, _opts), do: nil

  @spec primary([t() | nil]) :: t() | nil
  def primary(diagnoses) when is_list(diagnoses) do
    diagnoses
    |> Enum.reject(&is_nil/1)
    |> Enum.sort_by(&priority/1)
    |> List.first()
  end

  def primary(_diagnoses), do: nil

  defp classify(evidence, recovery_state) do
    cond do
      cancelled?(evidence) ->
        {:cancelled_or_superseded, "cancelled_or_superseded"}

      backend_watchdog_timeout?(evidence) ->
        {:backend_watchdog_timeout, "backend_watchdog_timeout"}

      runtime_worker_crash?(evidence) ->
        {:runtime_worker_crash, "runtime_worker_crash"}

      workflow_step_failed?(evidence) ->
        {:workflow_step_failed, "workflow_step_failed"}

      authorization_or_configuration?(evidence) ->
        {:authorization_or_configuration, "authorization_or_configuration"}

      grounding_validation?(evidence) ->
        {:grounding_validation, "grounding_validation"}

      tool_or_live_fact?(evidence) ->
        {:tool_or_live_fact, "tool_or_live_fact"}

      memory_or_context?(evidence) ->
        {:memory_or_context, "memory_or_context"}

      structured_contract?(evidence) ->
        {:structured_contract, "structured_contract"}

      provider_rate_limit?(evidence) ->
        {:provider_rate_limit, "provider_rate_limit"}

      provider_timeout?(evidence) ->
        {:provider_timeout, "provider_timeout"}

      provider_transport?(evidence) ->
        {:provider_transport, "provider_transport"}

      route_exhausted?(evidence, recovery_state) ->
        {:route_exhausted, "route_exhausted"}

      true ->
        {:unknown, "unknown"}
    end
  end

  defp failure_evidence?(evidence) do
    evidence["status"] in ["failed", "retrying", "cancelled"] or
      evidence["state"] in ["failed", "retrying", "cancelled", "discarded", "retryable"] or
      runtime_origin?(evidence["origin"]) or
      present?(evidence["error_type"]) or
      present?(evidence["failure_category"]) or
      present?(evidence["contract_failure"]) or
      present?(evidence["strict_schema_failure_category"]) or
      present?(evidence["terminal_failure_reason"])
  end

  defp cancelled?(evidence) do
    evidence["state"] == "cancelled" or
      evidence["status"] == "cancelled" or
      cancelled_value?(evidence)
  end

  defp cancelled_value?(evidence) do
    matches_any?(
      evidence,
      ["error_type", "failure_category", "terminal_failure_reason"],
      fn value ->
        value in @cancelled_values or contains_any?(value, @cancelled_values)
      end
    )
  end

  defp backend_watchdog_timeout?(evidence) do
    evidence["failure_category"] == "backend_turn_deadline" or
      evidence["timeout_layer"] == "backend_watchdog" or
      (contains_any?(evidence["worker"], ["turndeadlineworker"]) and
         evidence["error_type"] == "timeout")
  end

  defp runtime_worker_crash?(evidence) do
    (evidence["origin"] == "hub_runtime_job" and evidence["state"] in ["discarded", "retryable"]) or
      contains_any?(evidence["latest_error"], [
        "caseclauseerror",
        "case clause",
        "functionclauseerror",
        "postgrex.error"
      ])
  end

  defp workflow_step_failed?(evidence) do
    evidence["origin"] == "hub_workflow_step" and
      evidence["state"] in ["failed", "retrying"]
  end

  defp authorization_or_configuration?(evidence) do
    evidence["error_type"] in @authorization_errors or
      evidence["strict_schema_failure_category"] == "route_admission_failed" or
      contains_any?(evidence["failure_category"], [
        "authorization",
        "configuration",
        "admission",
        "budget_exceeded",
        "content_too_large",
        "safety_blocked"
      ]) or provider_http_status(evidence) in [400, 401, 402, 403, 404, 413]
  end

  defp grounding_validation?(evidence) do
    matches_any?(
      evidence,
      ["failure_category", "contract_failure", "terminal_failure_reason"],
      fn value ->
        contains_any?(value, ["grounding", "unsupported_grounding_claim", "evidence_integrity"])
      end
    )
  end

  defp tool_or_live_fact?(evidence) do
    matches_any?(
      evidence,
      ["error_type", "failure_category", "contract_failure", "terminal_failure_reason"],
      fn value ->
        contains_any?(value, ["tool", "live_fact", "native_tool"])
      end
    )
  end

  defp memory_or_context?(evidence) do
    matches_any?(
      evidence,
      ["error_type", "failure_category", "contract_failure", "terminal_failure_reason"],
      fn value ->
        contains_any?(value, ["memory", "context_compaction", "context_assembly"])
      end
    )
  end

  defp structured_contract?(evidence) do
    present?(evidence["strict_schema_failure_category"]) or
      present?(evidence["contract_failure"]) or
      contains_any?(evidence["failure_category"], [
        "structured",
        "contract",
        "blank_answer",
        "invalid_response"
      ]) or
      (evidence["error_type"] == "invalid_response" and
         truthy?(evidence["structured_output_requested"]))
  end

  defp provider_rate_limit?(evidence) do
    evidence["error_type"] == "rate_limited" or
      evidence["failure_category"] == "rate_limited" or provider_http_status(evidence) == 429
  end

  defp provider_timeout?(evidence) do
    evidence["error_type"] == "timeout" or
      evidence["failure_category"] in @timeout_values or
      evidence["strict_schema_failure_category"] == "timeout" or
      provider_http_status(evidence) in [408, 504]
  end

  defp provider_transport?(evidence) do
    evidence["error_type"] in @transport_errors or
      evidence["failure_category"] in @transport_errors or
      evidence["strict_schema_failure_category"] == "provider_http_error" or
      provider_http_status(evidence) in 500..599
  end

  defp route_exhausted?(evidence, recovery_state) do
    recovery_state != :recovered and
      (truthy?(evidence["ordered_route_exhausted"]) or
         evidence["response_retry_decision"] == "terminal_phase_failure" or
         contains_any?(evidence["terminal_failure_reason"], ["route", "retry_exhausted"]))
  end

  defp recovery_state(evidence, opts) do
    case Keyword.get(opts, :recovered) do
      true -> :recovered
      false -> :unrecovered
      nil -> normalize_recovery(evidence["recovery_state"])
    end
  end

  defp normalize_recovery(value) when value in [:recovered, "recovered"], do: :recovered
  defp normalize_recovery(value) when value in [:unrecovered, "unrecovered"], do: :unrecovered
  defp normalize_recovery(_value), do: :unknown

  defp severity(_category, :recovered), do: :warning
  defp severity("cancelled_or_superseded", _recovery), do: :info
  defp severity("unknown", _recovery), do: :info
  defp severity(_category, :unknown), do: :warning
  defp severity(_category, :unrecovered), do: :critical

  defp recovery_summary(summary, :recovered),
    do: summary <> " A later stored attempt completed successfully, so this is a recovered event."

  defp recovery_summary(summary, :unrecovered),
    do: summary <> " No later stored success currently resolves this failure."

  defp recovery_summary(summary, :unknown),
    do: summary <> " Recovery cannot be established from the available bounded evidence."

  defp evidence_references(evidence, opts) do
    evidence
    |> evidence_reference_pairs()
    |> Enum.flat_map(fn {key, reference} ->
      if present?(evidence[key]), do: [reference], else: []
    end)
    |> maybe_add_recovery_reference(Keyword.get(opts, :recovered))
    |> Enum.uniq()
  end

  defp maybe_add_recovery_reference(references, recovered) when is_boolean(recovered),
    do: references ++ [recovery_reference(references)]

  defp maybe_add_recovery_reference(references, _recovered), do: references

  defp recovery_reference(references) do
    if Enum.any?(references, &String.starts_with?(&1, "runtime.")) do
      "runtime.recovery_state"
    else
      "attempt.siblings.status"
    end
  end

  defp priority(%__MODULE__{} = diagnosis) do
    {
      recovery_priority(diagnosis.recovery_state),
      severity_priority(diagnosis.severity),
      Enum.find_index(@rule_order, &(&1 == diagnosis.rule_id)) || length(@rule_order)
    }
  end

  defp recovery_priority(:unrecovered), do: 0
  defp recovery_priority(:unknown), do: 1
  defp recovery_priority(:recovered), do: 2
  defp severity_priority(:critical), do: 0
  defp severity_priority(:warning), do: 1
  defp severity_priority(:info), do: 2

  defp normalize(evidence) do
    provider_correlation = map_value(evidence, "provider_correlation")

    %{
      "origin" => normalized_value(evidence, "origin"),
      "worker" => normalized_value(evidence, "worker"),
      "job_id" => normalized_value(evidence, "job_id"),
      "turn_id" => normalized_value(evidence, "turn_id"),
      "status" => normalized_value(evidence, "status"),
      "state" => normalized_value(evidence, "state"),
      "stage" => normalized_value(evidence, "stage"),
      "error_type" => normalized_value(evidence, "error_type"),
      "failure_category" => normalized_value(evidence, "failure_category"),
      "timeout_layer" => normalized_value(evidence, "timeout_layer"),
      "latest_error" => normalized_value(evidence, "latest_error"),
      "contract_failure" => normalized_value(evidence, "contract_failure"),
      "strict_schema_failure_category" =>
        normalized_value(evidence, "strict_schema_failure_category"),
      "workflow_phase" => normalized_value(evidence, "workflow_phase"),
      "structured_output_requested" => map_value(evidence, "structured_output_requested"),
      "response_retry_decision" => normalized_value(evidence, "response_retry_decision"),
      "ordered_route_exhausted" => map_value(evidence, "ordered_route_exhausted"),
      "terminal_failure_reason" => normalized_value(evidence, "terminal_failure_reason"),
      "provider_http_status" =>
        integer_value(evidence, "provider_http_status") ||
          integer_value(provider_correlation, "http_status"),
      "recovery_state" => map_value(evidence, "recovery_state")
    }
  end

  defp normalized_value(map, key) do
    case map_value(map, key) do
      value when is_atom(value) and not is_nil(value) -> Atom.to_string(value)
      value when is_binary(value) -> value |> String.trim() |> String.downcase()
      _value -> nil
    end
  end

  defp integer_value(map, key) do
    case map_value(map, key) do
      value when is_integer(value) ->
        value

      value when is_binary(value) ->
        case Integer.parse(value) do
          {integer, ""} -> integer
          _other -> nil
        end

      _value ->
        nil
    end
  end

  defp provider_http_status(evidence), do: evidence["provider_http_status"]

  defp evidence_reference_pairs(%{"origin" => origin}) when is_binary(origin) do
    [
      {"origin", "runtime.origin"},
      {"worker", "runtime.worker"},
      {"job_id", "runtime.job_id"},
      {"turn_id", "runtime.turn_id"},
      {"state", "runtime.state"},
      {"stage", "runtime.stage"},
      {"error_type", "runtime.error_type"},
      {"failure_category", "runtime.failure_category"},
      {"timeout_layer", "runtime.timeout_layer"},
      {"latest_error", "runtime.latest_error_type"}
    ]
  end

  defp evidence_reference_pairs(_evidence) do
    [
      {"status", "attempt.status"},
      {"error_type", "attempt.error_type"},
      {"failure_category", "attempt.metadata.failure_category"},
      {"contract_failure", "attempt.metadata.contract_failure"},
      {"strict_schema_failure_category", "attempt.metadata.strict_schema_failure_category"},
      {"workflow_phase", "attempt.metadata.workflow_phase"},
      {"response_retry_decision", "attempt.metadata.response_retry_decision"},
      {"ordered_route_exhausted", "attempt.metadata.ordered_route_exhausted"},
      {"terminal_failure_reason", "attempt.metadata.terminal_failure_reason"},
      {"provider_http_status", "attempt.io.provider_http_status"}
    ]
  end

  defp matches_any?(evidence, keys, matcher) do
    Enum.any?(keys, fn key ->
      value = evidence[key]
      is_binary(value) and matcher.(value)
    end)
  end

  defp contains_any?(value, needles) when is_binary(value),
    do: Enum.any?(needles, &String.contains?(value, &1))

  defp contains_any?(_value, _needles), do: false

  defp runtime_origin?(value)
       when value in ["hub_runtime_job", "hub_turn_lifecycle", "hub_workflow_step"],
       do: true

  defp runtime_origin?(_value), do: false
  defp truthy?(value), do: value in [true, "true", 1, "1"]
  defp present?(nil), do: false
  defp present?(""), do: false
  defp present?([]), do: false
  defp present?(value) when is_map(value), do: map_size(value) > 0
  defp present?(_value), do: true

  defp map_value(map, key) when is_map(map),
    do: Map.get(map, key) || Map.get(map, existing_atom(key))

  defp map_value(_map, _key), do: nil

  defp existing_atom(key) do
    String.to_existing_atom(key)
  rescue
    ArgumentError -> nil
  end
end
