defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Phase50Diagnostics do
  @moduledoc false

  @widget_qa_statuses ~w(passed failed skipped not_run)

  def build(prepared, usage, prompt_context_review, attempt_runtime_review)
      when is_map(prepared) and is_map(usage) and is_map(prompt_context_review) and
             is_map(attempt_runtime_review) do
    workflow_state = map_value(prompt_context_review, :workflow_state, %{})
    tier_tokens_by_phase = map_value(workflow_state, :prompt_layer_tokens_by_tier_and_phase, %{})
    attempt_totals = map_value(attempt_runtime_review, :totals, %{})

    %{
      prompt_tiers: %{
        tokens_by_phase: map_value(workflow_state, :prompt_layer_tokens_by_phase, %{}),
        tokens_by_tier_and_phase: tier_tokens_by_phase,
        total_tokens_by_tier: total_tokens_by_tier(tier_tokens_by_phase)
      },
      manifest_safety:
        map_value(prompt_context_review, :manifest_safety, empty_manifest_safety()),
      attempt_runtime: %{
        strict_chat_attempts: safe_integer(map_value(attempt_totals, :strict_chat_attempts, 0)),
        llm_attempt_runtime_attempts:
          safe_integer(map_value(attempt_totals, :strict_chat_attempt_runtime_attempts, 0)),
        strict_chat_runtime_status: strict_chat_runtime_status(attempt_totals),
        strict_response_format_attempts:
          safe_integer(map_value(attempt_totals, :strict_response_format_attempts, 0)),
        tool_call_attempts: safe_integer(map_value(attempt_totals, :tool_call_attempts, 0))
      },
      token_cost: %{
        input_tokens: safe_integer(map_value(usage, :input_tokens, 0)),
        output_tokens: safe_integer(map_value(usage, :output_tokens, 0)),
        estimated_cost_micros: safe_integer(map_value(usage, :estimated_cost_micros, 0)),
        provider_actual_cost_micros:
          safe_integer(map_value(usage, :provider_actual_cost_micros, 0))
      },
      widget_qa: %{
        status: widget_qa_status(prepared)
      }
    }
  end

  defp total_tokens_by_tier(tokens_by_phase) when is_map(tokens_by_phase) do
    Enum.reduce(tokens_by_phase, %{}, fn {_phase, tier_tokens}, totals ->
      Enum.reduce(safe_map(tier_tokens), totals, fn {tier, tokens}, acc ->
        tier = to_string(tier)

        if tier in ["stable", "context", "volatile"] do
          Map.update(acc, tier, safe_integer(tokens), &(&1 + safe_integer(tokens)))
        else
          acc
        end
      end)
    end)
  end

  defp total_tokens_by_tier(_tokens_by_phase), do: %{}

  defp strict_chat_runtime_status(totals) do
    strict_attempts = safe_integer(map_value(totals, :strict_chat_attempts, 0))
    runtime_attempts = safe_integer(map_value(totals, :strict_chat_attempt_runtime_attempts, 0))

    cond do
      strict_attempts == 0 -> "not_observed"
      strict_attempts == runtime_attempts -> "passed"
      true -> "failed"
    end
  end

  defp widget_qa_status(prepared) do
    status =
      prepared
      |> map_value(:opts, [])
      |> safe_keyword()
      |> Keyword.get(:widget_qa_status)
      |> normalize_status()

    if status in @widget_qa_statuses, do: status, else: "not_available"
  end

  defp normalize_status(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize_status(value) when is_binary(value), do: value
  defp normalize_status(_value), do: nil

  defp empty_manifest_safety do
    %{
      manifest_count: 0,
      layer_count: 0,
      message_count: 0,
      hashed_message_count: 0,
      tier_hash_count: 0,
      unsafe_content_field_count: 0,
      hash_only?: false,
      verified?: false
    }
  end

  defp map_value(map, key, default) when is_map(map) do
    Map.get(map, key, Map.get(map, Atom.to_string(key), default))
  end

  defp safe_map(value) when is_map(value), do: value
  defp safe_map(_value), do: %{}

  defp safe_keyword(value) when is_list(value), do: value
  defp safe_keyword(_value), do: []

  defp safe_integer(value) when is_integer(value), do: value

  defp safe_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> 0
    end
  end

  defp safe_integer(_value), do: 0
end
