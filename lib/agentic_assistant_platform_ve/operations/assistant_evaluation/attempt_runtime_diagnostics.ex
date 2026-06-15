defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluation.AttemptRuntimeDiagnostics do
  @moduledoc false

  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.LLM.Attempt

  @same_route_retry_policies ~w(
    structured_contract_retry
    openrouter_primary_model_contract_retry
  )

  @ordered_route_fallback_policies ~w(
    ordered_route_fallback
  )

  def build(attempts) do
    rows =
      attempts
      |> List.wrap()
      |> Enum.flat_map(&safe_row/1)

    %{
      rows: rows,
      totals: totals(rows)
    }
  end

  def aggregate(diagnostics) do
    rows =
      diagnostics
      |> List.wrap()
      |> Enum.flat_map(fn
        %{rows: rows} when is_list(rows) -> rows
        %{"rows" => rows} when is_list(rows) -> rows
        _diagnostic -> []
      end)

    %{
      totals: totals(rows),
      retry_policies: frequency(rows, :retry_policy),
      contract_failures: frequency(rows, :contract_failure),
      workflow_phases: frequency(rows, :workflow_phase),
      attempt_types: frequency(rows, :attempt_type),
      execution_modes: frequency(rows, :execution_mode),
      attempt_runtimes: frequency(rows, :attempt_runtime),
      route_ids: frequency(rows, :route_id)
    }
  end

  defp safe_row(%Attempt{} = attempt) do
    metadata = safe_metadata(attempt.metadata)

    [
      %{
        source: "chat",
        id: attempt.id,
        status: attempt.status,
        provider: attempt.provider,
        model: attempt.model,
        workflow_phase: safe_string(metadata["workflow_phase"]),
        attempt_type: safe_string(metadata["attempt_type"] || metadata["workflow_phase"]),
        execution_mode: execution_mode(metadata),
        attempt_runtime: attempt_runtime(metadata),
        route_id: safe_string(metadata["route_id"]),
        route_candidate_id: safe_string(metadata["route_candidate_id"]),
        retry_policy: safe_string(metadata["retry_policy"]),
        response_retry_decision: safe_string(metadata["response_retry_decision"]),
        contract_failure: safe_string(metadata["contract_failure"]),
        failure_category: safe_string(metadata["failure_category"]),
        route_fallback: truthy?(metadata["route_fallback"]),
        response_format_sent: truthy?(metadata["response_format_sent"]),
        structured_output_strict: truthy?(metadata["structured_output_strict"]),
        tools_sent: truthy?(metadata["tools_sent"]),
        tools_enabled: truthy?(metadata["tools_enabled"])
      }
      |> reject_empty()
    ]
  end

  defp safe_row(%ReasoningAttempt{} = attempt) do
    metadata = safe_metadata(attempt.metadata)

    [
      %{
        source: "agent_memory",
        id: attempt.id,
        status: attempt.status,
        provider: attempt.provider,
        model: attempt.model,
        workflow_phase: safe_string(metadata["workflow_phase"] || attempt.attempt_type),
        attempt_type: attempt.attempt_type,
        execution_mode: execution_mode(metadata),
        attempt_runtime: attempt_runtime(metadata),
        route_id: safe_string(metadata["route_id"]),
        route_candidate_id: safe_string(metadata["route_candidate_id"]),
        retry_policy: safe_string(metadata["retry_policy"]),
        response_retry_decision: safe_string(metadata["response_retry_decision"]),
        contract_failure: safe_string(metadata["contract_failure"]),
        failure_category: safe_string(metadata["failure_category"]),
        route_fallback: truthy?(metadata["route_fallback"]),
        response_format_sent: truthy?(metadata["response_format_sent"]),
        structured_output_strict: truthy?(metadata["structured_output_strict"]),
        tools_sent: truthy?(metadata["tools_sent"]),
        tools_enabled: truthy?(metadata["tools_enabled"])
      }
      |> reject_empty()
    ]
  end

  defp safe_row(_attempt), do: []

  defp totals(rows) do
    strict_chat_attempts =
      Enum.count(
        rows,
        &(&1.source == "chat" and &1.execution_mode == "strict_response_format")
      )

    strict_chat_attempt_runtime_attempts =
      Enum.count(
        rows,
        &(&1.source == "chat" and &1.execution_mode == "strict_response_format" and
            &1.attempt_runtime == "llm_attempt_runtime")
      )

    %{
      attempts: length(rows),
      chat_attempts: Enum.count(rows, &(&1.source == "chat")),
      agent_memory_attempts: Enum.count(rows, &(&1.source == "agent_memory")),
      strict_chat_attempts: strict_chat_attempts,
      strict_chat_attempt_runtime_attempts: strict_chat_attempt_runtime_attempts,
      strict_chat_attempt_runtime_complete:
        strict_chat_attempts > 0 and
          strict_chat_attempts == strict_chat_attempt_runtime_attempts,
      succeeded: Enum.count(rows, &(&1.status == "succeeded")),
      failed: Enum.count(rows, &(&1.status == "failed")),
      retrying: Enum.count(rows, &(&1.status == "retrying")),
      started: Enum.count(rows, &(&1.status == "started")),
      skipped: Enum.count(rows, &(&1.status == "skipped")),
      strict_response_format_attempts:
        Enum.count(rows, &(&1.execution_mode == "strict_response_format")),
      tool_call_attempts: Enum.count(rows, &(&1.execution_mode == "tool_call")),
      mixed_contract_attempts: Enum.count(rows, &(&1.execution_mode == "mixed_contract")),
      unknown_execution_mode_attempts: Enum.count(rows, &(&1.execution_mode == "unknown")),
      same_route_retry_attempts: Enum.count(rows, &same_route_retry_attempt?/1),
      same_route_retry_decisions: Enum.count(rows, &same_route_retry_decision?/1),
      ordered_route_fallback_attempts: Enum.count(rows, &ordered_route_fallback_attempt?/1),
      ordered_route_fallback_decisions: Enum.count(rows, &ordered_route_fallback_decision?/1),
      contract_failure_attempts: Enum.count(rows, &present?(&1[:contract_failure]))
    }
  end

  defp execution_mode(metadata) do
    strict? =
      truthy?(metadata["response_format_sent"]) or
        truthy?(metadata["structured_outputs_sent"]) or
        truthy?(metadata["structured_output_strict"])

    tool? =
      truthy?(metadata["tools_sent"]) or
        truthy?(metadata["tools_enabled"])

    cond do
      strict? and tool? -> "mixed_contract"
      strict? -> "strict_response_format"
      tool? -> "tool_call"
      true -> "unknown"
    end
  end

  defp attempt_runtime(%{"attempt_plan_version" => version}) when version in [1, "1"],
    do: "llm_attempt_runtime"

  defp attempt_runtime(_metadata), do: "legacy_or_unknown"

  defp same_route_retry_attempt?(row), do: row[:retry_policy] in @same_route_retry_policies

  defp same_route_retry_decision?(row), do: row[:response_retry_decision] == "route_retry"

  defp ordered_route_fallback_attempt?(row),
    do: row[:retry_policy] in @ordered_route_fallback_policies

  defp ordered_route_fallback_decision?(row),
    do: row[:response_retry_decision] == "ordered_route_fallback"

  defp frequency(rows, key) do
    rows
    |> Enum.map(&Map.get(&1, key))
    |> Enum.filter(&present?/1)
    |> Enum.frequencies()
  end

  defp safe_metadata(metadata) when is_map(metadata), do: metadata
  defp safe_metadata(_metadata), do: %{}

  defp safe_string(value) when is_binary(value), do: String.slice(value, 0, 160)
  defp safe_string(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp safe_string(_value), do: nil

  defp truthy?(value), do: value in [true, "true", 1, "1"]

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp reject_empty(row) do
    row
    |> Enum.reject(fn {_key, value} -> empty?(value) end)
    |> Map.new()
  end

  defp empty?(nil), do: true
  defp empty?(""), do: true
  defp empty?(_value), do: false
end
