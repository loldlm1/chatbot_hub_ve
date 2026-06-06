defmodule ChatbotHubVe.LLM.ContractFailure do
  @moduledoc """
  Classifies provider and structured-output failures for future attempt retries.

  This module is pure and behavior-neutral in Phase 49 Sprint 1. Later Sprints
  use it to drive bounded same-route retry and ordered-route fallback.
  """

  alias ChatbotHubVe.LLM.Error

  @retryable_contract_failures ~w(
    answer_text_required
    blank_answer_text
    invalid_answer_text
    invalid_evidence_gap
    invalid_json
    invalid_presentation_contract
    invalid_selected_products
    inconsistent_answer_now
    inconsistent_clarification
    inconsistent_evidence
    inconsistent_final_answer
    inconsistent_safety_limit
    inconsistent_tool_assessment
    inconsistent_turn_action
    invalid_shape
    missing_message_content
    missing_required_fields
    query_required
    structured_output_truncated_no_content
    tool_objective_required
    unexpected_final_tool_calls
    unsupported_grounding_claims
    unsafe_semantic_validation_output
  )

  @terminal_error_types ~w(
    safety_blocked
    unauthorized
    payment_required
    budget_exceeded
    content_too_large
    invalid_request
  )a

  @enforce_keys [:failure, :category]
  defstruct [
    :failure,
    :category,
    retryable: false,
    route_fallback: false,
    terminal: true,
    message_refusal: false
  ]

  @type t :: %__MODULE__{
          failure: String.t(),
          category: String.t(),
          retryable: boolean(),
          route_fallback: boolean(),
          terminal: boolean(),
          message_refusal: boolean()
        }

  def retryable_contract_failures, do: @retryable_contract_failures

  def classify(value, opts \\ [])

  def classify(%Error{} = error, opts) do
    cond do
      message_refusal?(error) ->
        terminal("message_refusal", "message_refusal", message_refusal: true)

      error.type in @terminal_error_types ->
        terminal(Atom.to_string(error.type), Error.failure_category(error))

      failure = contract_failure(error) ->
        classify_contract_failure(failure, opts)

      Error.retryable?(error) ->
        retryable(Atom.to_string(error.type), Error.failure_category(error), opts)

      true ->
        terminal(Atom.to_string(error.type), Error.failure_category(error))
    end
  end

  def classify(failure, opts) do
    classify_contract_failure(failure, opts)
  end

  def retryable?(%__MODULE__{retryable: retryable}), do: retryable
  def retryable?(value), do: value |> classify() |> retryable?()

  def route_fallback?(%__MODULE__{route_fallback: route_fallback}), do: route_fallback
  def route_fallback?(value), do: value |> classify() |> route_fallback?()

  def terminal?(%__MODULE__{terminal: terminal}), do: terminal
  def terminal?(value), do: value |> classify() |> terminal?()

  def structured_contract_failure?(%Error{} = error), do: is_binary(contract_failure(error))

  def structured_contract_failure?(value),
    do: normalized_failure(value) in @retryable_contract_failures

  def contract_failure(%Error{metadata: metadata}) do
    case metadata["contract_failure"] || metadata[:contract_failure] do
      failure when is_binary(failure) and failure != "" -> failure
      failure when is_atom(failure) and not is_nil(failure) -> Atom.to_string(failure)
      _other -> nil
    end
  end

  def contract_failure(_value), do: nil

  def message_refusal?(%Error{metadata: metadata}) do
    metadata["message_refusal_present"] in [true, "true"] or
      metadata[:message_refusal_present] in [true, "true"]
  end

  def message_refusal?(_value), do: false

  defp classify_contract_failure(failure, opts) do
    failure = normalized_failure(failure)
    category = category(failure)
    retryable = failure in @retryable_contract_failures and Keyword.get(opts, :retryable, true)

    route_fallback =
      retryable and not grounding_failure?(failure) and Keyword.get(opts, :route_fallback, true)

    %__MODULE__{
      failure: failure,
      category: category,
      retryable: retryable,
      route_fallback: route_fallback,
      terminal: not retryable
    }
  end

  defp retryable(failure, category, opts) do
    %__MODULE__{
      failure: failure,
      category: category,
      retryable: true,
      route_fallback: Keyword.get(opts, :route_fallback, true),
      terminal: false
    }
  end

  defp terminal(failure, category, opts \\ []) do
    %__MODULE__{
      failure: failure,
      category: category,
      message_refusal: Keyword.get(opts, :message_refusal, false)
    }
  end

  defp normalized_failure(failure) when is_atom(failure), do: Atom.to_string(failure)

  defp normalized_failure(failure) when is_binary(failure) do
    failure = String.downcase(failure)

    cond do
      String.contains?(failure, "structured_output_truncated_no_content") ->
        "structured_output_truncated_no_content"

      String.contains?(failure, "missing_message_content") ->
        "missing_message_content"

      String.contains?(failure, "blank_answer_text") ->
        "blank_answer_text"

      String.contains?(failure, "answer_text_required") ->
        "answer_text_required"

      String.contains?(failure, "invalid_answer_text") ->
        "invalid_answer_text"

      String.contains?(failure, "invalid_evidence_gap") ->
        "invalid_evidence_gap"

      String.contains?(failure, "invalid_presentation_contract") ->
        "invalid_presentation_contract"

      String.contains?(failure, "invalid_selected_products") ->
        "invalid_selected_products"

      String.contains?(failure, "tool_objective_required") ->
        "tool_objective_required"

      String.contains?(failure, "query_required") ->
        "query_required"

      String.contains?(failure, "unexpected_final_tool_calls") ->
        "unexpected_final_tool_calls"

      String.contains?(failure, "unsupported_grounding_claim") or
          String.contains?(failure, "claim_grounding") ->
        "unsupported_grounding_claims"

      String.contains?(failure, "missing_required") ->
        "missing_required_fields"

      String.contains?(failure, "invalid_json") ->
        "invalid_json"

      String.contains?(failure, "memory_content_forbidden") or
        String.contains?(failure, "forbidden_content") or
        String.contains?(failure, "rewritten_content") or
          String.contains?(failure, "new_memory") ->
        "unsafe_semantic_validation_output"

      String.contains?(failure, "invalid_shape") or
        String.contains?(failure, "invalid_root") or
        String.contains?(failure, "invalid_item") or
          String.contains?(failure, "unknown_") ->
        "invalid_shape"

      true ->
        failure
        |> String.replace(~r/[^a-z0-9_:-]+/, "_")
        |> String.trim("_")
        |> String.slice(0, 120)
    end
  end

  defp normalized_failure(failure), do: failure |> inspect() |> normalized_failure()

  defp category("invalid_json"), do: "invalid_structured_output"
  defp category("invalid_shape"), do: "invalid_structured_shape"
  defp category("missing_required_fields"), do: "invalid_structured_shape"
  defp category("blank_answer_text"), do: "blank_structured_answer"
  defp category("answer_text_required"), do: "blank_structured_answer"
  defp category("structured_output_truncated_no_content"), do: "structured_output_truncated"
  defp category("unexpected_final_tool_calls"), do: "unexpected_tool_calls"
  defp category("unsupported_grounding_claims"), do: "claim_grounding_failure"
  defp category("unsafe_semantic_validation_output"), do: "unsafe_semantic_validation_output"
  defp category(_failure), do: "structured_contract_failure"

  defp grounding_failure?("unsupported_grounding_claims"), do: true
  defp grounding_failure?(_failure), do: false
end
