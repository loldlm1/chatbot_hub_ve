defmodule AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers do
  import Plug.Conn
  import Phoenix.Controller

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error, as: LLMError

  @max_public_retry_after_ms 120_000

  def send_error(conn, status, code, message, metadata \\ %{}) do
    error =
      %{code: code, message: message}
      |> Map.merge(public_error_metadata(metadata))

    conn
    |> put_status(status)
    |> json(%{error: error})
    |> halt()
  end

  def public_error_metadata(%LLMError{} = error), do: public_error_metadata(error.metadata)

  def public_error_metadata(%{} = metadata) do
    metadata
    |> retry_after_ms()
    |> case do
      ms when is_integer(ms) and ms > 0 ->
        %{
          "retry_after_ms" => ms,
          "retry" => %{"after_ms" => ms}
        }

      _other ->
        %{}
    end
  end

  def public_error_metadata(_metadata), do: %{}

  defp retry_after_ms(metadata) when is_map(metadata) do
    retry = metadata["provider_retry"] || metadata[:provider_retry] || %{}

    [
      retry["cooldown_ms"],
      retry[:cooldown_ms],
      retry["retry_after_ms"],
      retry[:retry_after_ms]
    ]
    |> Enum.find_value(&normalize_public_retry_after_ms/1)
  end

  defp normalize_public_retry_after_ms(value) when is_integer(value) and value > 0,
    do: min(value, @max_public_retry_after_ms)

  defp normalize_public_retry_after_ms(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> min(integer, @max_public_retry_after_ms)
      _other -> nil
    end
  end

  defp normalize_public_retry_after_ms(_value), do: nil
end
