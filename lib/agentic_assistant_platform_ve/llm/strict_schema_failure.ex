defmodule AgenticAssistantPlatformVe.LLM.StrictSchemaFailure do
  @moduledoc """
  Classifies strict JSON Schema failures without replacing the broader provider
  failure categories used by existing dashboards.

  These labels are intentionally route-decision oriented. They distinguish
  malformed JSON, invalid object shape, missing OpenRouter content, truncation,
  timeout, and route admission failures while leaving the older
  `failure_category` field stable for historical reports.
  """

  alias AgenticAssistantPlatformVe.LLM.Error

  @shape_contract_failures ~w(
    answer_text_required
    blank_answer_text
    invalid_answer_text
    invalid_evidence_gap
    invalid_native_tool_arguments
    invalid_native_tool_call
    invalid_presentation_contract
    invalid_selected_products
    missing_required_fields
    query_required
    tool_objective_required
    unexpected_final_tool_calls
  )

  @provider_http_error_types ~w(
    unauthorized
    payment_required
    safety_blocked
    content_too_large
    budget_exceeded
    capacity_limited
    rate_limited
    temporary_unavailable
    provider_unavailable
  )a

  def put_metadata(metadata, %Error{} = error) when is_map(metadata) do
    case classify(error, metadata) do
      nil -> metadata
      category -> Map.put(metadata, "strict_schema_failure_category", category)
    end
  end

  def put_metadata(metadata, _error), do: metadata

  def classify(%Error{} = error), do: classify(error, %{})

  def classify(metadata) when is_map(metadata) do
    metadata
    |> normalize_metadata()
    |> classify_metadata()
  end

  def classify(_metadata), do: nil

  def classify(%Error{} = error, attempt_metadata) do
    metadata =
      attempt_metadata
      |> normalize_metadata()
      |> Map.merge(normalize_metadata(error.metadata))

    cond do
      error.type == :configuration_error ->
        "route_admission_failed"

      error.type == :timeout and strict_related?(metadata) ->
        "timeout"

      error.type in @provider_http_error_types and strict_related?(metadata) ->
        "provider_http_error"

      strict_related?(metadata) ->
        classify_metadata(metadata)

      true ->
        nil
    end
  end

  defp classify_metadata(metadata) do
    cond do
      truncated?(metadata) ->
        "structured_output_truncated"

      contract_failure(metadata) == "invalid_json" ->
        "invalid_json"

      contract_failure(metadata) == "missing_message_content" ->
        "missing_message_content"

      contract_failure(metadata) in @shape_contract_failures ->
        "invalid_shape"

      has_contract_failure?(metadata) ->
        "invalid_shape"

      true ->
        nil
    end
  end

  defp strict_related?(metadata) do
    truthy?(metadata["structured_output_requested"]) or
      truthy?(metadata["response_format_sent"]) or
      truthy?(metadata["structured_output_strict"]) or
      has_contract_failure?(metadata)
  end

  defp truncated?(metadata) do
    contract_failure(metadata) == "structured_output_truncated_no_content" or
      metadata["finish_reason"] == "length"
  end

  defp has_contract_failure?(metadata) do
    case contract_failure(metadata) do
      failure when is_binary(failure) and failure != "" -> true
      _failure -> false
    end
  end

  defp contract_failure(metadata), do: metadata["contract_failure"]

  defp truthy?(value), do: value in [true, "true"]

  defp normalize_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalize_metadata(_metadata), do: %{}
end
