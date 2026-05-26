defmodule ChatbotHubVe.LLM.Providers.Cerebras do
  @behaviour ChatbotHubVe.LLM.Provider

  alias ChatbotHubVe.LLM.AttemptIOAudits
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.ProviderCorrelation
  alias ChatbotHubVe.LLM.ProviderResponseDiagnostics
  alias ChatbotHubVe.LLM.Providers.Cerebras.RequestBuilder
  alias ChatbotHubVe.LLM.Providers.Cerebras.RuntimeConfig
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.Usage
  alias ChatbotHubVe.Usage.Pricing

  @provider "cerebras"
  @chat_path "/chat/completions"
  @default_base_url "https://api.cerebras.ai/v1"

  @impl true
  def complete(%Request{} = request, opts) do
    with {:ok, config} <- config(opts),
         {:ok, body} <- RequestBuilder.build(request, opts) do
      started_at = System.monotonic_time(:millisecond)
      wall_started_at = DateTime.utc_now(:millisecond)

      body = Map.put(body, "stream", false)
      _ignored = capture_request(request, opts, body)

      config
      |> req()
      |> Req.post(url: @chat_path, json: body)
      |> handle_completion_response(request, config, started_at, wall_started_at, opts)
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
         started_at,
         wall_started_at,
         opts
       )
       when status >= 200 and status < 300 do
    elapsed_ms = elapsed_ms(started_at)
    _ignored = capture_response(request, opts, body, status)

    with {:ok, content, tool_calls} <- response_parts_from_body(body),
         {:ok, usage} <- usage_from_body(body, request),
         {:ok, response} <-
           Response.new(%{
             content: content,
             provider: @provider,
             model: selected_model(body, request),
             latency_ms: elapsed_ms,
             usage: usage,
             metadata: response_metadata(body, response, wall_started_at, elapsed_ms),
             tool_calls: tool_calls
           }) do
      {:ok, response}
    else
      {:error, reason} ->
        {:error,
         Error.invalid_response(
           "Cerebras response did not match the hub response shape",
           ProviderResponseDiagnostics.success_parse_error_metadata(
             @provider,
             reason,
             body,
             response,
             request,
             wall_started_at,
             elapsed_ms
           )
         )}
    end
  end

  defp handle_completion_response(
         {:ok, %Req.Response{status: status, body: body} = response},
         _request,
         config,
         started_at,
         wall_started_at,
         opts
       ) do
    elapsed_ms = elapsed_ms(started_at)
    _ignored = capture_error(opts, body, status)

    {:error, error_for_status(status, body)}
    |> put_error_metadata(
      %{
        provider: @provider,
        status: status,
        elapsed_ms: elapsed_ms,
        configured_timeout_ms: config.timeout,
        request_phase: "http_response"
      },
      ProviderCorrelation.http_error(
        @provider,
        status,
        body,
        response,
        wall_started_at,
        elapsed_ms
      )
    )
  end

  defp handle_completion_response(
         {:error, %Req.TransportError{reason: reason}},
         _request,
         config,
         started_at,
         wall_started_at,
         opts
       ) do
    elapsed_ms = elapsed_ms(started_at)
    metadata = transport_metadata(reason, config, elapsed_ms)
    _ignored = capture_transport_error(opts, config, reason, elapsed_ms)

    correlation =
      ProviderCorrelation.transport_error(
        @provider,
        reason,
        config.timeout,
        wall_started_at,
        elapsed_ms
      )

    if reason in [:timeout, :recv_timeout, :etimedout] do
      {:error, Error.timeout("Cerebras request timed out", Map.merge(metadata, correlation))}
    else
      {:error,
       Error.provider_unavailable("Cerebras transport failed", Map.merge(metadata, correlation))}
    end
  end

  defp handle_completion_response(
         {:error, %Jason.DecodeError{}},
         _request,
         _config,
         _started_at,
         _wall_started_at,
         opts
       ) do
    _ignored = capture_decode_error(opts)

    {:error, Error.invalid_response("Cerebras returned invalid JSON")}
  end

  defp handle_completion_response(
         {:error, error},
         _request,
         _config,
         started_at,
         wall_started_at,
         opts
       ) do
    _ignored = capture_generic_error(opts, error, elapsed_ms(started_at))

    {:error, Error.provider_unavailable("Cerebras request failed", %{reason: inspect(error)})}
    |> put_error_metadata(
      %{},
      ProviderCorrelation.transport_error(
        @provider,
        :unknown,
        nil,
        wall_started_at,
        elapsed_ms(started_at)
      )
    )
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

    pricing = Pricing.estimate(:cerebras, model, input_tokens, output_tokens)

    {:ok,
     Usage.new(%{
       input_tokens: input_tokens,
       output_tokens: output_tokens,
       estimated_cost_micros: pricing.estimated_cost_micros,
       metadata:
         %{"total_tokens" => usage["total_tokens"]}
         |> Map.merge(Pricing.pricing_metadata(pricing.pricing))
     })}
  end

  defp usage_from_body(_body, _request), do: {:ok, %Usage{}}

  defp selected_model(%{"model" => model}, _request) when is_binary(model) and model != "",
    do: model

  defp selected_model(_body, %Request{model: model}) when is_binary(model), do: model
  defp selected_model(_body, _request), do: "unknown"

  defp response_metadata(body, %Req.Response{} = response, wall_started_at, elapsed_ms) do
    %{
      "id" => body["id"],
      "finish_reason" => get_in(body, ["choices", Access.at(0), "finish_reason"]),
      "reasoning_present" => reasoning_present?(body)
    }
    |> Map.merge(
      ProviderCorrelation.success(@provider, body, response, wall_started_at, elapsed_ms)
    )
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

  defp put_error_metadata({:error, %Error{} = error}, metadata, extra_metadata) do
    metadata =
      metadata
      |> stringify_metadata()
      |> ProviderCorrelation.merge_metadata(extra_metadata)

    {:error, %{error | metadata: ProviderCorrelation.merge_metadata(error.metadata, metadata)}}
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

  defp elapsed_ms(started_at), do: System.monotonic_time(:millisecond) - started_at

  defp capture_request(%Request{} = request, opts, body) do
    case Keyword.get(opts, :llm_attempt) do
      %ChatbotHubVe.LLM.Attempt{} = attempt ->
        AttemptIOAudits.capture_request(request.tenant_scope, attempt, body,
          provider: @provider,
          model: request.model
        )

      _other ->
        {:ok, nil}
    end
  end

  defp capture_response(%Request{} = request, opts, body, status) do
    case Keyword.get(opts, :llm_attempt) do
      %ChatbotHubVe.LLM.Attempt{} = attempt ->
        AttemptIOAudits.capture_response(request.tenant_scope, attempt, body,
          provider: @provider,
          model: selected_model(body, request),
          provider_http_status: status
        )

      _other ->
        {:ok, nil}
    end
  end

  defp capture_error(opts, body, status) do
    case Keyword.get(opts, :llm_attempt) do
      %ChatbotHubVe.LLM.Attempt{} = attempt ->
        AttemptIOAudits.capture_error(scope_from_attempt(attempt), attempt, body,
          provider: @provider,
          model: attempt.model,
          provider_http_status: status,
          failure_category: error_failure_category(status)
        )

      _other ->
        {:ok, nil}
    end
  end

  defp capture_transport_error(opts, config, reason, elapsed_ms) do
    case Keyword.get(opts, :llm_attempt) do
      %ChatbotHubVe.LLM.Attempt{} = attempt ->
        AttemptIOAudits.capture_error(
          scope_from_attempt(attempt),
          attempt,
          %{
            "error" => %{
              "type" => "transport",
              "reason" => Atom.to_string(reason),
              "configured_timeout_ms" => config.timeout,
              "elapsed_ms" => elapsed_ms
            }
          },
          provider: @provider,
          model: attempt.model,
          failure_category: "transport"
        )

      _other ->
        {:ok, nil}
    end
  end

  defp capture_decode_error(opts) do
    case Keyword.get(opts, :llm_attempt) do
      %ChatbotHubVe.LLM.Attempt{} = attempt ->
        AttemptIOAudits.capture_error(
          scope_from_attempt(attempt),
          attempt,
          %{"error" => %{"type" => "decode_error", "message" => "invalid_json"}},
          provider: @provider,
          model: attempt.model,
          failure_category: "invalid_json"
        )

      _other ->
        {:ok, nil}
    end
  end

  defp capture_generic_error(opts, error, elapsed_ms) do
    case Keyword.get(opts, :llm_attempt) do
      %ChatbotHubVe.LLM.Attempt{} = attempt ->
        AttemptIOAudits.capture_error(
          scope_from_attempt(attempt),
          attempt,
          %{
            "error" => %{
              "type" => "request_error",
              "reason" => inspect(error),
              "elapsed_ms" => elapsed_ms
            }
          },
          provider: @provider,
          model: attempt.model,
          failure_category: "provider_unavailable"
        )

      _other ->
        {:ok, nil}
    end
  end

  defp scope_from_attempt(%ChatbotHubVe.LLM.Attempt{} = attempt) do
    %ChatbotHubVe.Tenants.Scope{
      tenant_id: attempt.tenant_id,
      tenant_public_id: "unknown",
      status: "unknown",
      tier: "unknown"
    }
  end

  defp error_failure_category(status) when status == 429, do: "rate_limited"
  defp error_failure_category(status) when status in [408, 504], do: "receive_timeout"
  defp error_failure_category(status) when status >= 500, do: "provider_unavailable"
  defp error_failure_category(_status), do: "provider_http_error"
end
