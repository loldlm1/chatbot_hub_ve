defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.GenerationClient do
  @moduledoc """
  Small OpenRouter generation accounting client.

  The client returns normalized `LLM.Usage` values and safe metadata only. It
  does not persist raw provider payloads.
  """

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RuntimeConfig
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.UsageNormalizer

  @default_base_url "https://openrouter.ai/api/v1"
  @default_receive_timeout 15_000
  @generation_path "/generation"

  def fetch(generation_id, model, opts \\ [])

  def fetch(generation_id, model, opts) when is_binary(generation_id) and generation_id != "" do
    opts
    |> client_config()
    |> req()
    |> Req.get(url: @generation_path, params: [id: generation_id])
    |> handle_response(model)
  end

  def fetch(_generation_id, _model, _opts),
    do: {:error, Error.invalid_request("OpenRouter generation id is required")}

  defp client_config(opts) do
    openrouter_config = RuntimeConfig.config()

    %{
      base_url: Keyword.get(opts, :base_url) || openrouter_config[:base_url] || @default_base_url,
      api_key: Keyword.get(opts, :api_key) || openrouter_config[:api_key],
      receive_timeout:
        Keyword.get(opts, :receive_timeout) ||
          Keyword.get(opts, :timeout) ||
          openrouter_config[:generation_timeout] ||
          openrouter_config[:timeout] ||
          @default_receive_timeout
    }
  end

  defp req(config) do
    opts = [
      base_url: config.base_url,
      headers: [{"accept", "application/json"}],
      receive_timeout: config.receive_timeout,
      http_errors: :return,
      max_retries: 0
    ]

    if is_binary(config.api_key) and config.api_key != "" do
      Req.new(Keyword.put(opts, :auth, {:bearer, config.api_key}))
    else
      Req.new(opts)
    end
  end

  defp handle_response({:ok, %Req.Response{status: status, body: body}}, model)
       when status in 200..299 and is_map(body) do
    UsageNormalizer.generation_usage(body, model)
    |> case do
      {:ok, usage} -> {:ok, usage}
      {:error, :invalid_generation_payload} -> {:error, invalid_payload_error()}
    end
  end

  defp handle_response({:ok, %Req.Response{status: status}}, _model)
       when status in 200..299 do
    {:error, invalid_payload_error()}
  end

  defp handle_response({:ok, %Req.Response{status: status}}, _model)
       when status in [401, 402, 404] do
    {:error,
     Error.invalid_request("OpenRouter generation accounting is unavailable", %{
       provider: "openrouter",
       status: status,
       request_path: @generation_path,
       retryable: false
     })}
  end

  defp handle_response({:ok, %Req.Response{status: status}}, _model)
       when status in [408, 429, 500, 502, 503, 504] do
    {:error,
     Error.provider_unavailable("OpenRouter generation accounting request failed", %{
       provider: "openrouter",
       status: status,
       request_path: @generation_path,
       retryable: true
     })}
  end

  defp handle_response({:ok, %Req.Response{status: status}}, _model) do
    {:error,
     Error.invalid_response("OpenRouter generation accounting request failed", %{
       provider: "openrouter",
       status: status,
       request_path: @generation_path,
       retryable: false
     })}
  end

  defp handle_response({:error, %Req.TransportError{reason: reason}}, _model) do
    reason = safe_transport_reason(reason)

    error =
      if reason in ["timeout", "recv_timeout", "closed", "etimedout"] do
        Error.timeout("OpenRouter generation accounting request timed out", %{
          provider: "openrouter",
          request_path: @generation_path,
          transport_reason: reason,
          retryable: true
        })
      else
        Error.provider_unavailable("OpenRouter generation accounting transport failed", %{
          provider: "openrouter",
          request_path: @generation_path,
          transport_reason: reason,
          retryable: true
        })
      end

    {:error, error}
  end

  defp handle_response({:error, reason}, _model) do
    {:error,
     Error.provider_unavailable("OpenRouter generation accounting transport failed", %{
       provider: "openrouter",
       request_path: @generation_path,
       transport_reason: safe_transport_reason(reason),
       retryable: true
     })}
  end

  defp invalid_payload_error do
    Error.invalid_response("OpenRouter generation accounting payload was invalid", %{
      provider: "openrouter",
      request_path: @generation_path,
      retryable: false
    })
  end

  defp safe_transport_reason(reason) do
    reason
    |> inspect()
    |> Error.sanitize_message()
    |> String.trim("\"")
    |> String.trim_leading(":")
    |> String.slice(0, 120)
  end
end
