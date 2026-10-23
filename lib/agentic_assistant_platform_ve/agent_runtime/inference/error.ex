defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Error do
  @retryable_types ~w(timeout rate_limited temporary_unavailable provider_unavailable)a
  @types @retryable_types ++
           ~w(
             invalid_request configuration_error safety_blocked invalid_response unauthorized
             payment_required content_too_large budget_exceeded capacity_limited
             stream_aborted
           )a

  @enforce_keys [:type, :message]
  defstruct [:type, :message, retryable: false, metadata: %{}]

  @type t :: %__MODULE__{type: atom(), message: String.t(), retryable: boolean(), metadata: map()}

  def types, do: @types
  def retryable_types, do: @retryable_types

  def new(type, message \\ nil, metadata \\ %{}) do
    type = normalize_type(type)

    %__MODULE__{
      type: type,
      message: sanitize_message(message || default_message(type)),
      retryable: type in @retryable_types,
      metadata: sanitize_metadata(metadata)
    }
  end

  def timeout(message \\ "Provider timed out", metadata \\ %{}),
    do: new(:timeout, message, metadata)

  def rate_limited(message \\ "Provider rate limited", metadata \\ %{}),
    do: new(:rate_limited, message, metadata)

  def temporary_unavailable(message \\ "Provider temporarily unavailable", metadata \\ %{}),
    do: new(:temporary_unavailable, message, metadata)

  def provider_unavailable(message \\ "Provider unavailable", metadata \\ %{}),
    do: new(:provider_unavailable, message, metadata)

  def unauthorized(message \\ "Provider authorization failed", metadata \\ %{}),
    do: new(:unauthorized, message, metadata)

  def payment_required(message \\ "Provider payment required", metadata \\ %{}),
    do: new(:payment_required, message, metadata)

  def content_too_large(message \\ "LLM request is too large", metadata \\ %{}),
    do: new(:content_too_large, message, metadata)

  def budget_exceeded(message \\ "LLM budget exceeded", metadata \\ %{}),
    do: new(:budget_exceeded, message, metadata)

  def capacity_limited(message \\ "LLM capacity limited", metadata \\ %{}),
    do: new(:capacity_limited, message, metadata)

  def invalid_request(message \\ "Invalid LLM request", metadata \\ %{}),
    do: new(:invalid_request, message, metadata)

  def configuration_error(message \\ "LLM provider is not configured", metadata \\ %{}),
    do: new(:configuration_error, message, metadata)

  def safety_blocked(message \\ "LLM request was blocked", metadata \\ %{}),
    do: new(:safety_blocked, message, metadata)

  def invalid_response(message \\ "Invalid LLM response", metadata \\ %{}),
    do: new(:invalid_response, message, metadata)

  def stream_aborted(message \\ "LLM stream ended before completion", metadata \\ %{}),
    do: new(:stream_aborted, message, metadata)

  def retryable?(%__MODULE__{retryable: retryable}), do: retryable
  def retryable?(_error), do: false

  def failure_category(%__MODULE__{metadata: metadata} = error) do
    case metadata["failure_category"] || metadata[:failure_category] || metadata["failure_class"] ||
           metadata[:failure_class] do
      category when is_binary(category) and category != "" ->
        category

      _other ->
        do_failure_category(error)
    end
  end

  def sanitize_message(message) do
    message
    |> to_string()
    |> String.replace(~r/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/i, "[TOKEN]")
    |> String.replace(~r/(?:Bearer\s+)[A-Za-z0-9._~+\/=-]{8,}/i, "[TOKEN]")
    |> String.slice(0, 500)
  end

  defp normalize_type(type) when is_binary(type) do
    type
    |> String.trim()
    |> String.to_existing_atom()
    |> normalize_type()
  rescue
    ArgumentError -> :invalid_response
  end

  defp normalize_type(type) when type in @types, do: type
  defp normalize_type(_type), do: :invalid_response

  defp default_message(:timeout), do: "Provider timed out"
  defp default_message(:rate_limited), do: "Provider rate limited"
  defp default_message(:temporary_unavailable), do: "Provider temporarily unavailable"
  defp default_message(:provider_unavailable), do: "Provider unavailable"
  defp default_message(:unauthorized), do: "Provider authorization failed"
  defp default_message(:payment_required), do: "Provider payment required"
  defp default_message(:content_too_large), do: "LLM request is too large"
  defp default_message(:budget_exceeded), do: "LLM budget exceeded"
  defp default_message(:capacity_limited), do: "LLM capacity limited"
  defp default_message(:invalid_request), do: "Invalid LLM request"
  defp default_message(:configuration_error), do: "LLM provider is not configured"
  defp default_message(:safety_blocked), do: "LLM request was blocked"
  defp default_message(:invalid_response), do: "Invalid LLM response"
  defp default_message(:stream_aborted), do: "LLM stream ended before completion"

  defp do_failure_category(%__MODULE__{type: :rate_limited}), do: "rate_limited"
  defp do_failure_category(%__MODULE__{type: :stream_aborted}), do: "client_cancelled"

  defp do_failure_category(%__MODULE__{type: :timeout, metadata: metadata}) do
    cond do
      metadata["status"] == 408 or metadata[:status] == 408 -> "provider_408"
      metadata["transport_reason"] in ["recv_timeout", "timeout"] -> "receive_timeout"
      metadata["transport_reason"] in ["etimedout"] -> "transport_timeout"
      true -> "receive_timeout"
    end
  end

  defp do_failure_category(%__MODULE__{type: :provider_unavailable}),
    do: "provider_unavailable"

  defp do_failure_category(%__MODULE__{type: :temporary_unavailable}),
    do: "provider_unavailable"

  defp do_failure_category(%__MODULE__{metadata: %{"contract_failure" => "invalid_json"}}),
    do: "invalid_structured_output"

  defp do_failure_category(%__MODULE__{metadata: %{"contract_failure" => "blank_answer_text"}}),
    do: "blank_structured_answer"

  defp do_failure_category(%__MODULE__{
         metadata: %{"contract_failure" => "structured_output_truncated_no_content"}
       }),
       do: "structured_output_truncated"

  defp do_failure_category(%__MODULE__{metadata: %{"contract_failure" => failure}})
       when is_binary(failure) and failure != "",
       do: "structured_contract_failure"

  defp do_failure_category(_error), do: "unknown_provider_failure"

  defp sanitize_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end

  defp sanitize_metadata(_metadata), do: %{}
end
