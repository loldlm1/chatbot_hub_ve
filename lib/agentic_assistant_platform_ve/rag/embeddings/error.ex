defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Error do
  @retryable_types [:timeout, :rate_limited, :temporary_unavailable]
  @types @retryable_types ++ [:configuration_error, :invalid_request, :invalid_response]

  @enforce_keys [:type, :message, :retryable]
  defstruct [:type, :message, :retryable, metadata: %{}]

  @type t :: %__MODULE__{
          type: atom(),
          message: String.t(),
          retryable: boolean(),
          metadata: map()
        }

  def new(type, message \\ nil, metadata \\ %{}) when type in @types do
    %__MODULE__{
      type: type,
      message: sanitize_message(message || default_message(type)),
      retryable: type in @retryable_types,
      metadata: safe_metadata(metadata)
    }
  end

  def timeout(message \\ nil, metadata \\ %{}), do: new(:timeout, message, metadata)
  def rate_limited(message \\ nil, metadata \\ %{}), do: new(:rate_limited, message, metadata)

  def temporary_unavailable(message \\ nil, metadata \\ %{}),
    do: new(:temporary_unavailable, message, metadata)

  def configuration_error(message \\ nil, metadata \\ %{}),
    do: new(:configuration_error, message, metadata)

  def invalid_request(message \\ nil, metadata \\ %{}),
    do: new(:invalid_request, message, metadata)

  def invalid_response(message \\ nil, metadata \\ %{}),
    do: new(:invalid_response, message, metadata)

  def sanitize_message(message) when is_binary(message), do: String.slice(message, 0, 500)
  def sanitize_message(nil), do: nil
  def sanitize_message(message), do: message |> inspect() |> String.slice(0, 500)

  defp default_message(:timeout), do: "Embedding provider timed out"
  defp default_message(:rate_limited), do: "Embedding provider rate limited the request"

  defp default_message(:temporary_unavailable),
    do: "Embedding provider is temporarily unavailable"

  defp default_message(:configuration_error), do: "Embedding provider is not configured"
  defp default_message(:invalid_request), do: "Embedding request is invalid"
  defp default_message(:invalid_response), do: "Embedding response is invalid"

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), safe_value(value)} end)
    |> Enum.reject(fn {key, _value} ->
      normalized = String.downcase(key)

      Enum.any?(
        ~w(api_key apikey token secret password authorization bearer),
        &String.contains?(normalized, &1)
      )
    end)
    |> Map.new()
  end

  defp safe_metadata(_metadata), do: %{}

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 500)
  defp safe_value(value) when is_integer(value) or is_boolean(value) or is_nil(value), do: value
  defp safe_value(value) when is_float(value), do: value
  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value) when is_list(value), do: Enum.map(value, &safe_value/1)
  defp safe_value(value), do: value |> inspect() |> String.slice(0, 500)
end
