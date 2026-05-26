defmodule ChatbotHubVe.LLM.Providers.OpenRouter do
  @behaviour ChatbotHubVe.LLM.Provider

  alias ChatbotHubVe.LLM.CostEstimator
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.AttemptIOAudits
  alias ChatbotHubVe.LLM.ProviderCorrelation
  alias ChatbotHubVe.LLM.ProviderResponseDiagnostics
  alias ChatbotHubVe.LLM.Providers.OpenRouter.RequestBuilder
  alias ChatbotHubVe.LLM.Providers.OpenRouter.RuntimeConfig
  alias ChatbotHubVe.LLM.Providers.OpenRouter.StreamParser
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.Usage

  @provider "openrouter"
  @chat_path "/chat/completions"
  @default_base_url "https://openrouter.ai/api/v1"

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
    with {:ok, config} <- config(opts),
         {:ok, body} <- RequestBuilder.build(request, Keyword.put(opts, :stream, true)) do
      body = Map.put(body, "stream", true)
      _ignored = capture_request(request, opts, body)

      {:ok, stream_request(config, body, request)}
    end
  end

  defp config(opts) do
    openrouter_config = RuntimeConfig.config()

    api_key = opts[:api_key] || openrouter_config[:api_key]

    if is_binary(api_key) and api_key != "" do
      {:ok,
       %{
         api_key: api_key,
         base_url: opts[:base_url] || openrouter_config[:base_url] || @default_base_url,
         timeout: opts[:timeout] || openrouter_config[:timeout] || 15_000,
         stream_timeout: opts[:stream_timeout] || openrouter_config[:stream_timeout] || 45_000
       }}
    else
      {:error, Error.configuration_error("OPENROUTER_API_KEY is not configured")}
    end
  end

  defp req(config) do
    Req.new(
      base_url: config.base_url,
      auth: {:bearer, config.api_key},
      headers: [
        {"accept", "application/json"},
        {"content-type", "application/json"},
        {"x-openrouter-experimental-metadata", "enabled"}
      ],
      receive_timeout: config.timeout,
      http_errors: :return,
      max_retries: 0
    )
  end

  defp stream_request(config, body, %Request{} = request) do
    Stream.resource(
      fn ->
        ref = make_ref()
        parent = self()

        task =
          Task.async(fn ->
            config = %{config | timeout: config.stream_timeout}

            result =
              config
              |> req()
              |> Req.post(
                url: @chat_path,
                json: Map.put(body, "stream", true),
                into: fn {:data, data}, {req, resp} ->
                  send(parent, {ref, {:data, data}})
                  {:cont, {req, resp}}
                end
              )

            send(parent, {ref, {:done, result}})
          end)

        {ref, task, StreamParser.new(request)}
      end,
      fn
        nil ->
          {:halt, nil}

        {ref, task, parser} ->
          receive do
            {^ref, {:data, data}} ->
              {events, parser} = StreamParser.parse(parser, data)
              {events, {ref, task, parser}}

            {^ref, {:done, result}} ->
              {events, parser} = StreamParser.finish(parser, result)
              _parser = parser
              {events, nil}

            {task_ref, _task_result} when task_ref == task.ref ->
              {[], {ref, task, parser}}

            {:DOWN, _monitor_ref, :process, pid, reason} when pid == task.pid ->
              handle_task_down(ref, task, parser, reason)
          after
            config.stream_timeout ->
              Task.shutdown(task, :brutal_kill)
              {[StreamEvent.failed(Error.timeout("OpenRouter stream timed out"))], nil}
          end
      end,
      fn
        nil ->
          :ok

        {_ref, task, _parser} ->
          Task.shutdown(task, :brutal_kill)
      end
    )
  end

  defp handle_task_down(ref, task, parser, :normal) do
    receive do
      {^ref, {:done, result}} ->
        {events, _parser} = StreamParser.finish(parser, result)
        {events, nil}

      {task_ref, _task_result} when task_ref == task.ref ->
        {[], {ref, task, parser}}
    after
      0 ->
        {[], {ref, task, parser}}
    end
  end

  defp handle_task_down(_ref, _task, _parser, reason) do
    error =
      Error.provider_unavailable("OpenRouter stream failed", %{reason: inspect(reason)})

    {[StreamEvent.failed(error)], nil}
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
           "OpenRouter response did not match the hub response shape",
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
    _ignored = capture_error(opts, config, body, status)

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
      {:error, Error.timeout("OpenRouter request timed out", Map.merge(metadata, correlation))}
    else
      {:error,
       Error.provider_unavailable("OpenRouter transport failed", Map.merge(metadata, correlation))}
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

    {:error, Error.invalid_response("OpenRouter returned invalid JSON")}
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

    {:error, Error.provider_unavailable("OpenRouter request failed", %{reason: inspect(error)})}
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
    text =
      content
      |> Enum.map(fn
        %{"type" => "text", "text" => text} when is_binary(text) -> text
        %{"text" => text} when is_binary(text) -> text
        _other -> ""
      end)
      |> Enum.join("")
      |> String.trim()

    text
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

    estimated_cost_micros =
      case CostEstimator.estimate(:openrouter, model, input_tokens, output_tokens) do
        {:ok, estimate} -> estimate.estimated_cost_micros
        {:error, _error} -> 0
      end

    {:ok,
     Usage.new(%{
       input_tokens: input_tokens,
       output_tokens: output_tokens,
       estimated_cost_micros: estimated_cost_micros,
       metadata:
         %{"total_tokens" => usage["total_tokens"]}
         |> Map.merge(pricing_metadata(model, input_tokens, output_tokens))
     })}
  end

  defp usage_from_body(_body, _request), do: {:ok, %Usage{}}

  defp selected_model(%{"model" => model}, _request) when is_binary(model) and model != "",
    do: model

  defp selected_model(_body, %Request{model: model}) when is_binary(model), do: model
  defp selected_model(_body, _request), do: "unknown"

  defp pricing_metadata(model, input_tokens, output_tokens) do
    case CostEstimator.estimate(:openrouter, model, input_tokens, output_tokens) do
      {:ok, estimate} -> ChatbotHubVe.Usage.Pricing.pricing_metadata(estimate.pricing)
      {:error, _error} -> %{}
    end
  end

  defp response_metadata(body, %Req.Response{} = response, wall_started_at, elapsed_ms) do
    %{
      "id" => body["id"],
      "finish_reason" => get_in(body, ["choices", Access.at(0), "finish_reason"]),
      "generation_id" => response |> Req.Response.get_header("x-generation-id") |> List.first(),
      "openrouter" => safe_openrouter_metadata(body)
    }
    |> Map.merge(ProviderResponseDiagnostics.response_shape_metadata(body))
    |> Map.merge(
      ProviderCorrelation.success(@provider, body, response, wall_started_at, elapsed_ms)
    )
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == %{} end)
    |> Map.new()
  end

  defp safe_openrouter_metadata(%{} = body) do
    body
    |> Map.get("openrouter_metadata", %{})
    |> safe_metadata_map()
    |> maybe_put_selected_provider(body)
    |> maybe_put_provider_responses(body["provider_responses"])
  end

  defp safe_openrouter_metadata(_body), do: %{}

  defp safe_metadata_map(metadata) when is_map(metadata) do
    metadata
    |> Map.take(["provider_name", "provider", "latency", "generation_id"])
    |> Map.new(fn {key, value} -> {to_string(key), safe_metadata_value(value)} end)
  end

  defp safe_metadata_map(_metadata), do: %{}

  defp maybe_put_provider_responses(metadata, responses) when is_list(responses) do
    providers =
      responses
      |> Enum.filter(&is_map/1)
      |> Enum.map(fn response ->
        response
        |> Map.take([
          "endpoint_id",
          "id",
          "latency",
          "model_permaslug",
          "provider_name",
          "status"
        ])
        |> Map.new(fn {key, value} -> {to_string(key), safe_metadata_value(value)} end)
      end)
      |> Enum.take(8)

    if providers == [], do: metadata, else: Map.put(metadata, "providers", providers)
  end

  defp maybe_put_provider_responses(metadata, _responses), do: metadata

  defp maybe_put_selected_provider(%{"providers" => providers} = metadata, _body)
       when is_list(providers) and providers != [],
       do: metadata

  defp maybe_put_selected_provider(metadata, %{} = body) do
    selected =
      body
      |> get_in(["openrouter_metadata", "endpoints", "available"])
      |> selected_endpoint()

    provider_name = body["provider"] || selected["provider"]
    model = selected["model"] || body["model"]

    if is_binary(provider_name) and provider_name != "" do
      Map.put(metadata, "providers", [
        %{
          "provider_name" => safe_metadata_value(provider_name),
          "model_permaslug" => safe_metadata_value(model),
          "status" => 200
        }
      ])
    else
      metadata
    end
  end

  defp selected_endpoint(endpoints) when is_list(endpoints) do
    Enum.find(endpoints, %{}, fn
      %{"selected" => true} -> true
      _other -> false
    end)
  end

  defp selected_endpoint(_endpoints), do: %{}

  defp safe_metadata_value(value) when is_binary(value), do: String.slice(value, 0, 160)

  defp safe_metadata_value(value) when is_number(value) or is_boolean(value) or is_nil(value),
    do: value

  defp safe_metadata_value(value), do: value |> inspect() |> String.slice(0, 160)

  defp error_for_status(status, body) do
    message = error_message(body)
    metadata = error_metadata(status, message)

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
  defp error_message(_body), do: "OpenRouter request failed"

  defp error_metadata(404, message) when is_binary(message) do
    metadata = %{status: 404}

    if String.contains?(String.downcase(message), "no endpoints found") do
      Map.put(metadata, :failure_class, "route_admission_failed")
    else
      metadata
    end
  end

  defp error_metadata(status, _message), do: %{status: status, provider: @provider}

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

  defp capture_error(opts, config, body, status) do
    case Keyword.get(opts, :llm_attempt) do
      %ChatbotHubVe.LLM.Attempt{} = attempt ->
        AttemptIOAudits.capture_error(scope_from_attempt(attempt), attempt, body,
          provider: @provider,
          model: attempt.model,
          provider_http_status: status,
          failure_category: error_failure_category(status, config)
        )

      _other ->
        {:ok, nil}
    end
  end

  defp capture_transport_error(opts, config, reason, elapsed_ms) do
    case Keyword.get(opts, :llm_attempt) do
      %ChatbotHubVe.LLM.Attempt{} = attempt ->
        AttemptIOAudits.capture_error(
          scope_from_attempt(nil, attempt),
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
          scope_from_attempt(nil, attempt),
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
          scope_from_attempt(nil, attempt),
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

  defp scope_from_attempt(%ChatbotHubVe.LLM.Attempt{} = attempt),
    do: scope_from_attempt(nil, attempt)

  defp scope_from_attempt(_tenant, %ChatbotHubVe.LLM.Attempt{} = attempt) do
    %ChatbotHubVe.Tenants.Scope{
      tenant_id: attempt.tenant_id,
      tenant_public_id: "unknown",
      status: "unknown",
      tier: "unknown"
    }
  end

  defp error_failure_category(status, _config) when status == 429, do: "rate_limited"
  defp error_failure_category(status, _config) when status in [408, 504], do: "receive_timeout"
  defp error_failure_category(status, _config) when status >= 500, do: "provider_unavailable"
  defp error_failure_category(_status, _config), do: "provider_http_error"
end
