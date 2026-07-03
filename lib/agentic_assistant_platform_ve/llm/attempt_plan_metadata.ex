defmodule AgenticAssistantPlatformVe.LLM.AttemptPlanMetadata do
  @moduledoc """
  Converts `LLM.AttemptPlan` structs into safe audit and telemetry metadata.
  """

  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.LLM.AttemptPlan

  @version 1

  @safe_extra_keys MapSet.new(~w(
    attempt_type
    candidate_count
    context_budget_mode
    failure_category
    input_message_count
    input_token_estimate
    output_tokens
    phase_call_index
    phase_retry_index
    provider
    provider_name
    retry_policy
    route_candidate_id
    route_candidate_index
    route_candidate_role
    route_id
    schema_name
    schema_version
    selected_model
    selected_provider
    status
    task
    workflow_contract
    workflow_phase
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
  ))

  @sensitive_key_fragments ~w(
    authorization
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
    token
  )

  def from_plan(%AttemptPlan{} = plan, extra_metadata \\ %{}) do
    extra_metadata
    |> safe_metadata()
    |> Map.merge(base_metadata(plan))
    |> reject_empty()
  end

  def safe_metadata(%{} = metadata) do
    metadata
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      key = key |> to_string() |> String.slice(0, 120)

      cond do
        is_nil(value) ->
          acc

        sensitive_metadata_key?(key) ->
          acc

        true ->
          Map.put(acc, key, sanitize_value(value, [key]))
      end
    end)
  end

  def safe_metadata(_metadata), do: %{}

  defp base_metadata(%AttemptPlan{} = plan) do
    %{
      "attempt_plan_version" => @version,
      "attempt_type" => plan.attempt_type,
      "workflow_phase" => plan.workflow_phase,
      "execution_mode" => Atom.to_string(plan.execution_mode),
      "requested_provider" => plan.requested_provider || plan.provider,
      "requested_model" => plan.requested_model || plan.model,
      "selected_provider" => plan.selected_provider || plan.provider,
      "selected_model" => plan.selected_model || plan.model,
      "route_id" => plan.route_id,
      "route_candidate_id" => plan.route_candidate_id,
      "route_candidate_index" => plan.route_candidate_index,
      "route_candidate_role" => plan.route_candidate_role,
      "route_candidate_models" => plan.route_candidate_models,
      "candidate_route_ids" => plan.candidate_route_ids,
      "retry_policy" => plan.retry_policy,
      "phase_retry_index" => plan.phase_retry_index,
      "route_retry_index" => plan.route_retry_index,
      "fallback" => plan.fallback,
      "fallback_from_route_id" => plan.fallback_from_route_id,
      "fallback_reason" => plan.fallback_reason,
      "response_format_sent" => plan.response_format_sent,
      "structured_output_strict" => plan.response_format_strict,
      "structured_output_schema_name" => plan.response_format_schema_name,
      "structured_outputs_sent" => plan.structured_outputs_sent,
      "tools_enabled" => plan.tools_enabled,
      "tools_sent" => plan.tools_sent,
      "tool_choice_sent" => plan.tool_choice_sent,
      "tool_choice_value" => plan.tool_choice_value,
      "context_budget_mode" => plan.token_budget_mode,
      "max_output_tokens" => plan.max_output_tokens,
      "input_hash" => encode_hash(plan.input_hash),
      "input_message_count" => plan.input_message_count,
      "schema_name" => plan.schema_name,
      "schema_version" => plan.schema_version,
      "schema_hash" => encode_hash(plan.schema_hash)
    }
  end

  defp sanitize_value(%{} = map, path) do
    map
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      key = key |> to_string() |> String.slice(0, 120)

      cond do
        is_nil(value) ->
          acc

        sensitive_metadata_key?(key) ->
          acc

        true ->
          Map.put(acc, key, sanitize_value(value, [key | path]))
      end
    end)
  end

  defp sanitize_value(values, path) when is_list(values) do
    values
    |> Enum.take(50)
    |> Enum.map(&sanitize_value(&1, path))
  end

  defp sanitize_value(value, path) when is_binary(value) do
    value
    |> JSONSanitizer.redact_string(path)
    |> String.slice(0, 500)
  end

  defp sanitize_value(value, _path)
       when is_integer(value) or is_float(value) or is_boolean(value) or is_nil(value),
       do: value

  defp sanitize_value(value, _path), do: value |> inspect() |> String.slice(0, 500)

  defp sensitive_metadata_key?(key) do
    normalized = JSONSanitizer.normalize_key(key)

    cond do
      normalized in @safe_extra_keys ->
        false

      JSONSanitizer.sensitive_key?(normalized) ->
        true

      true ->
        Enum.any?(@sensitive_key_fragments, &String.contains?(normalized, &1))
    end
  end

  defp reject_empty(metadata) do
    metadata
    |> Enum.reject(fn {_key, value} -> empty?(value) end)
    |> Map.new()
  end

  defp empty?(nil), do: true
  defp empty?(""), do: true
  defp empty?([]), do: true
  defp empty?(%{} = value), do: map_size(value) == 0
  defp empty?(_value), do: false

  defp encode_hash(nil), do: nil
  defp encode_hash(hash) when is_binary(hash), do: Base.encode16(hash, case: :lower)
  defp encode_hash(hash), do: hash |> inspect() |> String.slice(0, 180)
end
