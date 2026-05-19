defmodule ChatbotHubVe.LLM.Providers.OpenRouter.StreamParser do
  alias ChatbotHubVe.LLM.CostEstimator
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.Usage

  defstruct request: nil,
            buffer: "",
            content: "",
            model: nil,
            usage: %{},
            metadata: %{},
            structured_output?: false,
            started?: false,
            done?: false,
            failed?: false

  def new(%Request{} = request) do
    %__MODULE__{
      request: request,
      model: request.model,
      structured_output?: is_map(request.metadata["response_format"])
    }
  end

  def parse(%__MODULE__{} = parser, data) when is_binary(data) do
    {frames, buffer} =
      (parser.buffer <> data)
      |> String.split("\n\n")
      |> split_complete_frames()

    {events, parser} =
      Enum.reduce(frames, {[], %{parser | buffer: buffer}}, fn frame, {events, parser} ->
        {frame_events, parser} = parse_frame(parser, frame)
        {events ++ frame_events, parser}
      end)

    {events, parser}
  end

  def finish(%__MODULE__{done?: true} = parser, {:ok, %Req.Response{status: status}})
      when status >= 200 and status < 300 do
    {[], parser}
  end

  def finish(%__MODULE__{failed?: true} = parser, _result), do: {[], parser}

  def finish(%__MODULE__{} = parser, {:ok, %Req.Response{status: status}})
      when status >= 200 and status < 300 do
    {events, parser} =
      if parser.buffer != "" do
        parse(%{parser | buffer: ""}, parser.buffer <> "\n\n")
      else
        {[], parser}
      end

    if parser.done? do
      {events, parser}
    else
      {events ++ completed_events(parser), %{parser | done?: true}}
    end
  rescue
    _error ->
      {[StreamEvent.failed(Error.invalid_response("OpenRouter stream ended invalidly"))],
       %{parser | failed?: true}}
  end

  def finish(%__MODULE__{} = parser, {:ok, %Req.Response{status: status, body: body}}) do
    error = error_for_status(status, body)
    {[StreamEvent.failed(error)], %{parser | failed?: true}}
  end

  def finish(%__MODULE__{} = parser, {:error, %Req.TransportError{reason: reason}}) do
    error =
      if reason in [:timeout, :recv_timeout, :etimedout] do
        Error.timeout("OpenRouter stream timed out")
      else
        Error.provider_unavailable("OpenRouter stream transport failed", %{
          reason: inspect(reason)
        })
      end

    {[StreamEvent.failed(error)], %{parser | failed?: true}}
  end

  def finish(%__MODULE__{} = parser, {:error, error}) do
    {[
       StreamEvent.failed(
         Error.provider_unavailable("OpenRouter stream failed", %{reason: inspect(error)})
       )
     ], %{parser | failed?: true}}
  end

  defp parse_frame(%__MODULE__{} = parser, frame) do
    frame = String.trim(frame)

    cond do
      frame == "" ->
        {[], parser}

      String.starts_with?(frame, ":") ->
        {[], parser}

      data = data_payload(frame) ->
        parse_data(parser, data)

      true ->
        {[], parser}
    end
  end

  defp parse_data(%__MODULE__{} = parser, "[DONE]") do
    {completed_events(parser), %{parser | done?: true}}
  end

  defp parse_data(%__MODULE__{} = parser, data) do
    case Jason.decode(data) do
      {:ok, %{"error" => error_payload} = payload} ->
        error = stream_error(error_payload, payload)
        {[StreamEvent.failed(error)], %{parser | failed?: true}}

      {:ok, payload} ->
        handle_payload(parser, payload)

      {:error, _error} ->
        {[StreamEvent.failed(Error.invalid_response("OpenRouter stream returned invalid JSON"))],
         %{parser | failed?: true}}
    end
  end

  defp handle_payload(%__MODULE__{} = parser, payload) do
    parser =
      parser
      |> maybe_put_model(payload)
      |> maybe_put_usage(payload)
      |> maybe_put_metadata(payload)

    {events, parser} =
      payload
      |> get_in(["choices", Access.at(0), "delta"])
      |> delta_events(parser)

    {events, parser}
  end

  defp delta_events(nil, parser) do
    maybe_started(parser, [])
  end

  defp delta_events(delta, parser) when is_map(delta) do
    content = delta["content"]
    tool_calls = delta["tool_calls"]
    parser = append_content(parser, content)

    events =
      []
      |> maybe_add_delta(content, parser)
      |> maybe_add_tool_delta(tool_calls)

    maybe_started(parser, events)
  end

  defp maybe_started(%__MODULE__{started?: true} = parser, events), do: {events, parser}

  defp maybe_started(%__MODULE__{} = parser, events) do
    {[StreamEvent.started(%{"provider" => "openrouter"}) | events], %{parser | started?: true}}
  end

  defp maybe_add_delta(events, _content, %__MODULE__{structured_output?: true}), do: events

  defp maybe_add_delta(events, content, _parser) when is_binary(content) and content != "" do
    events ++ [StreamEvent.delta(content)]
  end

  defp maybe_add_delta(events, _content, _parser), do: events

  defp maybe_add_tool_delta(events, tool_calls) when is_list(tool_calls) and tool_calls != [] do
    events ++ [StreamEvent.tool_call_delta(%{"tool_calls" => sanitize_tool_calls(tool_calls)})]
  end

  defp maybe_add_tool_delta(events, _tool_calls), do: events

  defp append_content(parser, content) when is_binary(content) and content != "" do
    %{parser | content: parser.content <> content}
  end

  defp append_content(parser, _content), do: parser

  defp completed_events(%__MODULE__{} = parser) do
    content = String.trim(parser.content)

    if content == "" do
      [StreamEvent.failed(Error.invalid_response("OpenRouter stream did not return content"))]
    else
      usage = usage(parser)

      case Response.new(%{
             content: content,
             provider: "openrouter",
             model: parser.model || parser.request.model || "unknown",
             usage: usage,
             metadata: parser.metadata
           }) do
        {:ok, response} -> [StreamEvent.completed(response)]
        {:error, _reason} -> [StreamEvent.failed(Error.invalid_response())]
      end
    end
  end

  defp usage(%__MODULE__{} = parser) do
    input_tokens = parser.usage["prompt_tokens"] || parser.usage["input_tokens"] || 0
    output_tokens = parser.usage["completion_tokens"] || parser.usage["output_tokens"] || 0

    estimated_cost_micros =
      case CostEstimator.estimate(
             :openrouter,
             parser.model || parser.request.model,
             input_tokens,
             output_tokens
           ) do
        {:ok, estimate} -> estimate.estimated_cost_micros
        {:error, _error} -> 0
      end

    Usage.new(%{
      input_tokens: input_tokens,
      output_tokens: output_tokens,
      estimated_cost_micros: estimated_cost_micros,
      metadata:
        %{"total_tokens" => parser.usage["total_tokens"]}
        |> Map.merge(pricing_metadata(parser, input_tokens, output_tokens))
    })
  end

  defp pricing_metadata(parser, input_tokens, output_tokens) do
    case CostEstimator.estimate(
           :openrouter,
           parser.model || parser.request.model,
           input_tokens,
           output_tokens
         ) do
      {:ok, estimate} -> ChatbotHubVe.Usage.Pricing.pricing_metadata(estimate.pricing)
      {:error, _error} -> %{}
    end
  end

  defp maybe_put_model(parser, %{"model" => model}) when is_binary(model) and model != "" do
    %{parser | model: model}
  end

  defp maybe_put_model(parser, _payload), do: parser

  defp maybe_put_usage(parser, %{"usage" => usage}) when is_map(usage) do
    %{parser | usage: usage}
  end

  defp maybe_put_usage(parser, _payload), do: parser

  defp maybe_put_metadata(parser, payload) do
    metadata =
      parser.metadata
      |> maybe_put_metadata_value("id", payload["id"])
      |> maybe_put_metadata_value(
        "finish_reason",
        get_in(payload, ["choices", Access.at(0), "finish_reason"])
      )
      |> maybe_put_metadata_value("provider", payload["provider"])
      |> maybe_put_stream_correlation(payload["id"])

    %{parser | metadata: metadata}
  end

  defp maybe_put_stream_correlation(metadata, id) when is_binary(id) and id != "" do
    Map.put_new(metadata, "provider_correlation", %{
      "provider" => "openrouter",
      "body_id" => String.slice(id, 0, 160),
      "generation_id" => String.slice(id, 0, 160),
      "received" => true
    })
  end

  defp maybe_put_stream_correlation(metadata, _id), do: metadata

  defp maybe_put_metadata_value(metadata, _key, nil), do: metadata
  defp maybe_put_metadata_value(metadata, _key, ""), do: metadata

  defp maybe_put_metadata_value(metadata, key, value) when is_binary(value),
    do: Map.put(metadata, key, String.slice(value, 0, 160))

  defp maybe_put_metadata_value(metadata, key, value) when is_number(value) or is_boolean(value),
    do: Map.put(metadata, key, value)

  defp maybe_put_metadata_value(metadata, _key, _value), do: metadata

  defp data_payload(frame) do
    payload =
      frame
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.filter(&String.starts_with?(&1, "data:"))
      |> Enum.map(fn "data:" <> data -> String.trim(data) end)
      |> Enum.join("\n")

    if payload == "", do: nil, else: payload
  end

  defp split_complete_frames(parts) do
    case List.pop_at(parts, -1) do
      {nil, _parts} -> {[], ""}
      {buffer, complete} -> {complete, buffer}
    end
  end

  defp sanitize_tool_calls(tool_calls) do
    Enum.map(tool_calls, fn
      %{} = call ->
        call
        |> Map.take(["id", "type", "function", "index"])
        |> then(fn call ->
          update_in(call, ["function"], fn
            %{} = function -> Map.take(function, ["name"])
            value -> value
          end)
        end)

      other ->
        inspect(other)
    end)
  end

  defp stream_error(%{"message" => message}, payload) when is_binary(message) do
    Error.provider_unavailable(message, %{
      code: get_in(payload, ["error", "code"]),
      finish_reason: get_in(payload, ["choices", Access.at(0), "finish_reason"])
    })
  end

  defp stream_error(_error_payload, _payload),
    do: Error.provider_unavailable("OpenRouter stream failed")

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
  defp error_message(_body), do: "OpenRouter stream failed"

  defp error_metadata(404, message) when is_binary(message) do
    metadata = %{status: 404}

    if String.contains?(String.downcase(message), "no endpoints found") do
      Map.put(metadata, :failure_class, "route_admission_failed")
    else
      metadata
    end
  end

  defp error_metadata(status, _message), do: %{status: status}
end
