defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.MetadataClient do
  @moduledoc """
  Safe Req client for OpenRouter model and endpoint metadata.
  """

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RuntimeConfig

  @default_base_url "https://openrouter.ai/api/v1"
  @default_receive_timeout 15_000

  def list_models(opts \\ []) do
    "/models"
    |> get_json(opts)
    |> case do
      {:ok, %{"data" => models}} when is_list(models) -> {:ok, models}
      {:ok, _body} -> {:error, invalid_payload_error("/models")}
      {:error, %Error{}} = error -> error
    end
  end

  def fetch_model(model_id, opts \\ [])

  def fetch_model(model_id, opts) when is_binary(model_id) do
    with {:ok, models} <- list_models(opts),
         %{} = model <- Enum.find(models, &(Map.get(&1, "id") == model_id)) do
      {:ok, model}
    else
      nil -> {:error, not_found_error("/models")}
      {:error, %Error{}} = error -> error
      _other -> {:error, invalid_payload_error("/models")}
    end
  end

  def fetch_model(_model_id, _opts), do: {:error, Error.invalid_request("Invalid model id")}

  def list_model_endpoints(model_id, opts \\ [])

  def list_model_endpoints(model_id, opts) when is_binary(model_id) do
    path = "/models/#{encoded_model_path(model_id)}/endpoints"

    path
    |> get_json(opts)
    |> case do
      {:ok, %{"data" => %{"endpoints" => endpoints}}} when is_list(endpoints) ->
        {:ok, endpoints}

      {:ok, %{"endpoints" => endpoints}} when is_list(endpoints) ->
        {:ok, endpoints}

      {:ok, _body} ->
        {:error, invalid_payload_error(path)}

      {:error, %Error{}} = error ->
        error
    end
  end

  def list_model_endpoints(_model_id, _opts),
    do: {:error, Error.invalid_request("Invalid model id")}

  defp get_json(path, opts) do
    config = client_config(opts)

    config
    |> req()
    |> Req.get(url: path)
    |> handle_response(path)
  end

  defp client_config(opts) do
    openrouter_config = RuntimeConfig.config()

    %{
      base_url: Keyword.get(opts, :base_url) || openrouter_config[:base_url] || @default_base_url,
      api_key: Keyword.get(opts, :api_key) || openrouter_config[:api_key],
      receive_timeout:
        Keyword.get(opts, :receive_timeout) ||
          Keyword.get(opts, :timeout) ||
          openrouter_config[:metadata_timeout] ||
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

  defp handle_response({:ok, %Req.Response{status: status, body: body}}, _path)
       when status in 200..299 and is_map(body) do
    {:ok, body}
  end

  defp handle_response({:ok, %Req.Response{status: status}}, path) when status in 200..299 do
    {:error, invalid_payload_error(path)}
  end

  defp handle_response({:ok, %Req.Response{status: 404}}, path),
    do: {:error, not_found_error(path)}

  defp handle_response({:ok, %Req.Response{status: status}}, path) do
    {:error,
     Error.provider_unavailable("OpenRouter metadata request failed", %{
       provider: "openrouter",
       status: status,
       request_path: path
     })}
  end

  defp handle_response({:error, %Req.TransportError{reason: reason}}, path) do
    reason = safe_transport_reason(reason)

    error =
      if reason in ["timeout", "recv_timeout", "closed"] do
        Error.timeout("OpenRouter metadata request timed out", %{
          provider: "openrouter",
          request_path: path,
          transport_reason: reason
        })
      else
        Error.provider_unavailable("OpenRouter metadata transport failed", %{
          provider: "openrouter",
          request_path: path,
          transport_reason: reason
        })
      end

    {:error, error}
  end

  defp handle_response({:error, reason}, path) do
    {:error,
     Error.provider_unavailable("OpenRouter metadata transport failed", %{
       provider: "openrouter",
       request_path: path,
       transport_reason: safe_transport_reason(reason)
     })}
  end

  defp invalid_payload_error(path) do
    Error.invalid_response("OpenRouter metadata payload was invalid", %{
      provider: "openrouter",
      request_path: path
    })
  end

  defp not_found_error(path) do
    Error.invalid_request("OpenRouter metadata resource was not found", %{
      provider: "openrouter",
      status: 404,
      request_path: path
    })
  end

  defp encoded_model_path(model_id) do
    model_id
    |> String.split("/")
    |> Enum.map_join("/", fn segment -> URI.encode(segment, &URI.char_unreserved?/1) end)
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
