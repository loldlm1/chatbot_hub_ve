defmodule ChatbotHubVe.LLM.Providers.Cerebras do
  @behaviour ChatbotHubVe.LLM.Provider

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Providers.Cerebras.RequestBuilder
  alias ChatbotHubVe.LLM.Providers.Cerebras.RuntimeConfig
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.Usage

  @provider "cerebras"
  @chat_path "/chat/completions"
  @default_base_url "https://api.cerebras.ai/v1"

  @pricing_micros_per_million %{
    "gpt-oss-120b" => %{prompt: 350_000, completion: 750_000}
  }

  @impl true
  def complete(%Request{} = request, opts) do
    with {:ok, config} <- config(opts),
         {:ok, body} <- RequestBuilder.build(request, opts) do
      started_at = System.monotonic_time(:millisecond)

      config
      |> req()
      |> Req.post(url: @chat_path, json: Map.put(body, "stream", false))
      |> handle_completion_response(request, config, started_at)
    end
  end

  @impl true
  def stream(%Request{} = request, opts) do
    stream =
      Stream.resource(
        fn -> :started end,
        fn
          :started ->
            {[StreamEvent.started()], {:complete, complete(request, opts)}}

          {:complete, {:ok, %Response{} = response}} ->
            {[StreamEvent.completed(response)], :done}

          {:complete, {:error, %Error{} = error}} ->
            {[StreamEvent.failed(error)], :done}

          :done ->
            {:halt, :done}
        end,
        fn _state -> :ok end
      )

    {:ok, stream}
  end

  defp config(opts) do
    cerebras_config = RuntimeConfig.config()
    api_key = opts[:api_key] || cerebras_config[:api_key]

    if is_binary(api_key) and api_key != "" do
      {:ok,
       %{
         api_key: api_key,
         base_url: opts[:base_url] || cerebras_config[:base_url] || @default_base_url,
         timeout: opts[:timeout] || cerebras_config[:timeout] || 30_000
       }}
    else
      {:error, Error.configuration_error("CEREBRAS_API_KEY is not configured")}
    end
  end

  defp req(config) do
    Req.new(
      base_url: config.base_url,
      auth: {:bearer, config.api_key},
      headers: [
        {"accept", "application/json"},
        {"content-type", "application/json"}
      ],
      receive_timeout: config.timeout,
      http_errors: :return,
      max_retries: 0
    )
  end

  defp handle_completion_response(
         {:ok, %Req.Response{status: status, body: body} = response},
         %Request{} = request,
         _config,
         _started_at
       )
       when status >= 200 and status < 300 do
    with {:ok, content, tool_calls} <- response_parts_from_body(body),
         {:ok, usage} <- usage_from_body(body, request),
         {:ok, response} <-
           Response.new(%{
             content: content,
             provider: @provider,
             model: selected_model(body, request),
             usage: usage,
             metadata: response_metadata(body, response),
             tool_calls: tool_calls
           }) do
      {:ok, response}
    else
      {:error, %Error{} = error} -> {:error, error}
      {:error, _reason} -> {:error, Error.invalid_response()}
    end
  end

  defp handle_completion_response(
         {:ok, %Req.Response{status: status, body: body}},
         _request,
         config,
         started_at
       ) do
    elapsed_ms = System.monotonic_time(:millisecond) - started_at

    {:error, error_for_status(status, body)}
    |> put_error_metadata(%{
      provider: @provider,
      status: status,
      elapsed_ms: elapsed_ms,
      configured_timeout_ms: config.timeout,
      request_phase: "http_response"
    })
  end

  defp handle_completion_response(
         {:error, %Req.TransportError{reason: reason}},
         _request,
         config,
         started_at
       ) do
    elapsed_ms = System.monotonic_time(:millisecond) - started_at
    metadata = transport_metadata(reason, config, elapsed_ms)

    if reason in [:timeout, :recv_timeout, :etimedout] do
      {:error, Error.timeout("Cerebras request timed out", metadata)}
    else
      {:error, Error.provider_unavailable("Cerebras transport failed", metadata)}
    end
  end

  defp handle_completion_response({:error, %Jason.DecodeError{}}, _request, _config, _started_at) do
    {:error, Error.invalid_response("Cerebras returned invalid JSON")}
  end

  defp handle_completion_response({:error, error}, _request, _config, _started_at) do
    {:error, Error.provider_unavailable("Cerebras request failed", %{reason: inspect(error)})}
  end

  defp response_parts_from_body(%{"choices" => [%{"message" => message} | _]})
       when is_map(message) do
    content = content_from_message(message)
    tool_calls = normalize_tool_calls(message["tool_calls"])

    if content != "" or tool_calls != [] do
      {:ok, content, tool_calls}
    else
      {:error, :missing_content}
    end
  end

  defp response_parts_from_body(_body), do: {:error, :missing_content}

  defp content_from_message(%{"content" => content}) when is_binary(content), do: content

  defp content_from_message(%{"content" => content}) when is_list(content) do
    content
    |> Enum.map(fn
      %{"type" => "text", "text" => text} when is_binary(text) -> text
      %{"text" => text} when is_binary(text) -> text
      _other -> ""
    end)
    |> Enum.join("")
    |> String.trim()
  end

  defp content_from_message(_message), do: ""

  defp normalize_tool_calls(tool_calls) when is_list(tool_calls) do
    tool_calls
    |> Enum.filter(&is_map/1)
    |> Enum.map(&Map.take(&1, ["id", "type", "function"]))
  end

  defp normalize_tool_calls(_tool_calls), do: []

  defp usage_from_body(%{"usage" => usage, "model" => model}, %Request{} = request)
       when is_map(usage) do
    input_tokens = usage["prompt_tokens"] || usage["input_tokens"] || 0
    output_tokens = usage["completion_tokens"] || usage["output_tokens"] || 0
    model = if is_binary(model), do: model, else: request.model

    {:ok,
     Usage.new(%{
       input_tokens: input_tokens,
       output_tokens: output_tokens,
       estimated_cost_micros: estimated_cost_micros(model, input_tokens, output_tokens),
       metadata: %{"total_tokens" => usage["total_tokens"]}
     })}
  end

  defp usage_from_body(_body, _request), do: {:ok, %Usage{}}

  defp estimated_cost_micros(model, input_tokens, output_tokens) do
    case Map.get(@pricing_micros_per_million, model) do
      %{prompt: prompt, completion: completion} ->
        cost_micros(input_tokens, prompt) + cost_micros(output_tokens, completion)

      _other ->
        0
    end
  end

  defp cost_micros(tokens, micros_per_million) do
    tokens
    |> nonnegative()
    |> Kernel.*(micros_per_million)
    |> Kernel.+(999_999)
    |> div(1_000_000)
  end

  defp nonnegative(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative(_value), do: 0

  defp selected_model(%{"model" => model}, _request) when is_binary(model) and model != "",
    do: model

  defp selected_model(_body, %Request{model: model}) when is_binary(model), do: model
  defp selected_model(_body, _request), do: "unknown"

  defp response_metadata(body, %Req.Response{} = response) do
    %{
      "id" => body["id"],
      "finish_reason" => get_in(body, ["choices", Access.at(0), "finish_reason"]),
      "request_id" => response |> Req.Response.get_header("x-request-id") |> List.first(),
      "reasoning_present" => reasoning_present?(body)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp reasoning_present?(body) do
    case get_in(body, ["choices", Access.at(0), "message", "reasoning"]) do
      value when is_binary(value) and value != "" -> true
      _other -> nil
    end
  end

  defp error_for_status(status, body) do
    message = error_message(body)
    metadata = %{status: status, provider: @provider}

    case status do
      400 -> Error.invalid_request(message, metadata)
      401 -> Error.unauthorized(message, metadata)
      402 -> Error.payment_required(message, metadata)
      403 -> Error.unauthorized(message, metadata)
      408 -> Error.timeout(message, metadata)
      413 -> Error.content_too_large(message, metadata)
      422 -> Error.invalid_request(message, metadata)
      429 -> Error.rate_limited(message, metadata)
      status when status in [500, 502, 503] -> Error.provider_unavailable(message, metadata)
      _status -> Error.invalid_response(message, metadata)
    end
  end

  defp error_message(%{"error" => %{"message" => message}}) when is_binary(message), do: message
  defp error_message(%{"error" => message}) when is_binary(message), do: message
  defp error_message(%{"message" => message}) when is_binary(message), do: message
  defp error_message(_body), do: "Cerebras request failed"

  defp put_error_metadata({:error, %Error{} = error}, metadata) do
    {:error, %{error | metadata: Map.merge(error.metadata, stringify_metadata(metadata))}}
  end

  defp transport_metadata(reason, config, elapsed_ms) do
    %{
      provider: @provider,
      transport_reason: Atom.to_string(reason),
      elapsed_ms: elapsed_ms,
      configured_timeout_ms: config.timeout,
      request_phase: "transport"
    }
  end

  defp stringify_metadata(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end
end
