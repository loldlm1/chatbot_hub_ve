defmodule AgenticAssistantPlatformVe.Providers.ReqLLMTransport do
  @moduledoc """
  Finite ReqLLM calls and single-consumption native BeamWeaver streams.

  Credentials are resolved immediately before dispatch. There are no implicit
  retries, environment credential fallbacks, tool execution or provider fallbacks.
  Only bounded classifications and whitelisted usage cross the transport boundary.
  """

  alias BeamWeaver.Core.Message
  alias BeamWeaver.Core.Messages.{AIChunk, ToolCall, ToolCallChunk}
  alias BeamWeaver.Core.Tool
  alias BeamWeaver.Stream, as: BWStream
  alias ReqLLM.Context
  alias ReqLLM.StreamResponse

  @timeout 45_000
  @usage_keys ~w(input_tokens output_tokens total_tokens cached_tokens reasoning_tokens total_cost input_cost output_cost)a

  defmodule DispatchError do
    defexception [:reason]
    def message(_error), do: "Provider dispatch prevented"
  end

  @doc "Invokes one request and returns a native assistant message."
  def invoke(model, messages, opts) do
    opts = with_deadline(opts)

    with {:ok, context, request_opts} <- prepare(model, messages, opts, :invoke),
         {:ok, response} <- ReqLLM.generate_text(spec(model), context, request_opts),
         :ok <- guard(opts),
         {:ok, answer} <- answer(response, model) do
      {:ok, answer}
    else
      {:error, reason} -> {:error, safe_error(reason)}
    end
  rescue
    _error -> {:error, :provider_unavailable}
  catch
    :exit, _reason -> {:error, :provider_unavailable}
  end

  @doc "Builds a lazy stream; early termination closes its underlying transport."
  def stream(model, messages, opts) do
    opts = with_deadline(opts)

    {:ok,
     Stream.resource(
       fn -> start_stream(model, messages, opts) end,
       &next/1,
       &close/1
     )}
  end

  defp start_stream(model, messages, opts) do
    with {:ok, context, request_opts} <- prepare(model, messages, opts, :stream),
         {:ok, response} <- ReqLLM.stream_text(spec(model), context, request_opts) do
      initialize_stream(response, model, opts)
    else
      {:error, reason} -> %{error: safe_error(reason), terminal: false}
    end
  rescue
    _error -> %{error: :provider_unavailable, terminal: false}
  catch
    :exit, _reason -> %{error: :provider_unavailable, terminal: false}
  end

  defp initialize_stream(response, model, opts) do
    try do
      if register = opts[:register_cancel], do: register.(fn -> safe_close(response) end)

      %{
        response: response,
        iterator: {:enumerable, StreamResponse.events(response)},
        model: model,
        opts: opts,
        text: "",
        calls: [],
        usage: %{},
        terminal: false
      }
    rescue
      _error ->
        safe_close(response)
        %{error: :provider_unavailable, terminal: false}
    catch
      _kind, _reason ->
        safe_close(response)
        %{error: :provider_unavailable, terminal: false}
    end
  end

  defp next(%{terminal: true} = state), do: {:halt, state}
  defp next(%{error: error} = state), do: terminal_error(error, state)

  defp next(state) do
    with :ok <- guard(state.opts) do
      case pull(state.iterator) do
        {:ok, event, iterator} ->
          state = %{state | iterator: iterator}

          case guard(state.opts) do
            :ok -> project(event, state)
            {:error, reason} -> terminal_error(reason, state)
          end

        :done ->
          terminal_error(:invalid_provider_response, state)
      end
    else
      {:error, reason} -> terminal_error(reason, state)
    end
  rescue
    _error -> terminal_error(:provider_unavailable, state)
  catch
    :exit, _reason -> terminal_error(:provider_unavailable, state)
  end

  defp project(%{type: :text_delta, data: text}, state) when is_binary(text) do
    if byte_size(state.text) + byte_size(text) <=
         Keyword.get(state.opts, :max_output_bytes, 65_536) do
      events = [event(:token, text), event(:message_chunk, %AIChunk{content: text})]
      {events, %{state | text: state.text <> text}}
    else
      terminal_error(:output_limit, state)
    end
  end

  defp project(%{type: type, data: data}, state)
       when type in [:tool_call_start, :tool_call_delta] do
    chunk = %ToolCallChunk{
      id: data[:id],
      index: data[:index] || 0,
      name: data[:name],
      args: data[:fragment] || get_in(data, [:metadata, :raw_arguments]) || ""
    }

    {[event(:tool_call_chunk, chunk)], state}
  end

  defp project(%{type: :tool_call, data: call}, state) do
    case tool_call(call) do
      {:ok, call} -> {[], %{state | calls: state.calls ++ [call]}}
      {:error, reason} -> terminal_error(reason, state)
    end
  end

  defp project(%{type: :usage, data: usage}, state), do: {[], %{state | usage: usage(usage)}}

  defp project(%{type: :finish, data: %{finish_reason: reason}}, state)
       when reason in [:stop, :tool_calls, :length] do
    with :ok <- guard(state.opts) do
      message = message(state.text, state.calls, state.usage, reason, state.model)

      {[event(:message, message), event(:done, result: message, usage: state.usage)],
       %{state | terminal: true}}
    else
      {:error, reason} -> terminal_error(reason, state)
    end
  end

  defp project(%{type: :finish}, state), do: terminal_error(:invalid_provider_response, state)
  defp project(%{type: :cancelled}, state), do: terminal_error(:cancelled, state)
  defp project(%{type: :error, data: error}, state), do: terminal_error(safe_error(error), state)
  defp project(_event, state), do: {[], state}

  defp terminal_error(reason, state), do: {[event(:error, reason)], %{state | terminal: true}}
  defp event(type, value), do: BWStream.envelope(BWStream.event(type, value))

  defp pull({:enumerable, enumerable}) do
    enumerable
    |> Enumerable.reduce({:cont, nil}, fn value, _ -> {:suspend, value} end)
    |> pulled()
  end

  defp pull({:continuation, continuation}), do: pulled(continuation.({:cont, nil}))
  defp pulled({:suspended, value, continuation}), do: {:ok, value, {:continuation, continuation}}
  defp pulled(_done), do: :done

  defp close(state) do
    if response = state[:response], do: safe_close(response)

    if match?({:continuation, _}, state[:iterator]) do
      {:continuation, continuation} = state.iterator
      continuation.({:halt, nil})
    end

    :ok
  rescue
    _error -> :ok
  catch
    :exit, _reason -> :ok
  end

  defp safe_close(response) do
    StreamResponse.close(response)
  rescue
    _error -> :ok
  catch
    :exit, _reason -> :ok
  end

  defp prepare(model, messages, opts, mode) do
    with :ok <- guard(opts),
         {:ok, connection} <- resolve(model, opts),
         :ok <- guard(opts),
         {:ok, context} <- context(messages),
         :ok <- before_dispatch(model, opts),
         :ok <- guard(opts) do
      remaining = min(opts[:timeout] || @timeout, opts[:deadline] - now())

      if remaining > 0 do
        request_opts = [
          max_retries: 0,
          total_timeout: remaining,
          receive_timeout: remaining,
          stream_idle_timeout: remaining,
          telemetry: [payloads: :none],
          max_tokens: Keyword.get(opts, :max_tokens, 1_024)
        ]

        request_opts =
          request_opts
          |> Keyword.merge(credentials(connection))
          |> Keyword.merge(dispatch_options(mode, opts, connection))

        request_opts =
          if connection[:base_url],
            do: Keyword.put(request_opts, :base_url, connection.base_url),
            else: request_opts

        request_opts =
          if opts[:tools],
            do: Keyword.put(request_opts, :tools, tools(opts[:tools])),
            else: request_opts

        {:ok, context, request_opts}
      else
        {:error, :deadline_exceeded}
      end
    end
  end

  defp dispatch_options(:stream, opts, connection) do
    [
      on_finch_request: fn request ->
        case guard(opts) do
          :ok ->
            Finch.Request.put_private(request, :req_llm_before_dispatch, fn ->
              dispatch_guard(opts, connection)
            end)

          {:error, reason} ->
            raise DispatchError, reason: reason
        end
      end
    ]
  end

  defp dispatch_options(:invoke, opts, connection) do
    [
      req_http_options: [
        redirect: false,
        adapter: fn request ->
          case dispatch_guard(opts, connection) do
            :ok -> Req.Finch.run(request)
            {:error, reason} -> {request, %DispatchError{reason: reason}}
          end
        end
      ]
    ]
  end

  defp dispatch_guard(opts, connection) do
    with :ok <- guard(opts),
         :ok <- before_wire(opts),
         :ok <- connection_guard(connection),
         do: guard(opts)
  end

  defp before_wire(opts) do
    if callback = opts[:before_wire], do: callback.(), else: :ok
  end

  defp connection_guard(
         %AgenticAssistantPlatformVe.Providers.Credentials.Resolved{} = connection
       ),
       do: AgenticAssistantPlatformVe.Providers.Credentials.wire_guard(connection)

  defp connection_guard(_), do: :ok

  defp resolve(model, opts) do
    case opts[:resolve_connection] do
      resolver when is_function(resolver, 1) ->
        with {:ok, connection} <- resolver.(model) do
          if connection[:tenant_id] == model.tenant_id and connection[:id] == model.connection_id and
               connection[:provider] == model.provider do
            {:ok, connection}
          else
            {:error, :forbidden}
          end
        end

      _other ->
        {:error, :provider_unavailable}
    end
  end

  defp credentials(%{auth_mode: :oauth, access_token: token} = connection)
       when is_binary(token) and byte_size(token) > 0 do
    [auth_mode: :oauth, access_token: token, chatgpt_account_id: connection[:chatgpt_account_id]]
  end

  defp credentials(%{auth_mode: :api_key, api_key: key})
       when is_binary(key) and byte_size(key) > 0,
       do: [api_key: key]

  defp spec(%{provider: :openai} = model),
    do: %{provider: :openai, id: model.model, extra: %{wire: %{protocol: "openai_chat"}}}

  defp spec(model), do: %{provider: model.provider, id: model.model}

  defp context(messages) do
    mapped = Enum.map(messages, &request_message/1)
    {:ok, Context.new(mapped)}
  rescue
    _error -> {:error, :invalid_request}
  end

  defp request_message(%Message{role: :system, content: text}) when is_binary(text),
    do: Context.system(text)

  defp request_message(%Message{role: :user, content: text}) when is_binary(text),
    do: Context.user(text)

  defp request_message(%Message{role: :tool, content: text} = message) when is_binary(text),
    do: Context.tool_result(message.tool_call_id, message.name, text)

  defp request_message(%Message{role: :assistant, content: text, tool_calls: calls})
       when is_binary(text) do
    calls = Enum.map(calls, &ReqLLM.ToolCall.new(&1.id, &1.name, Jason.encode!(&1.args)))
    Context.assistant(text, tool_calls: calls)
  end

  defp tools(tools) do
    Enum.map(tools, fn tool ->
      ReqLLM.Tool.new!(
        name: Tool.name(tool),
        description: Tool.description(tool),
        parameter_schema: Tool.input_schema(tool),
        callback: fn _args -> {:error, :transport_only} end
      )
    end)
  end

  defp answer(%{finish_reason: reason} = response, model)
       when reason in [:stop, :tool_calls, :length] do
    calls = ReqLLM.Response.tool_calls(response)

    Enum.reduce_while(calls, {:ok, []}, fn call, {:ok, acc} ->
      case tool_call(call) do
        {:ok, call} -> {:cont, {:ok, acc ++ [call]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, calls} ->
        {:ok,
         message(
           ReqLLM.Response.text(response) || "",
           calls,
           usage(response.usage),
           reason,
           model
         )}

      error ->
        error
    end
  end

  defp answer(_response, _model), do: {:error, :invalid_provider_response}

  defp tool_call(%{metadata: %{error: {:args_lost, _}}}),
    do: {:error, :invalid_provider_response}

  defp tool_call(%{id: id, name: name, arguments: args})
       when is_binary(id) and byte_size(id) > 0 and is_binary(name) and byte_size(name) > 0 and
              is_map(args),
       do: {:ok, %ToolCall{id: id, provider_id: id, call_id: id, name: name, args: args}}

  defp tool_call(%ReqLLM.ToolCall{} = call) do
    with id when is_binary(id) and byte_size(id) > 0 <- call.id,
         name when is_binary(name) and byte_size(name) > 0 <- ReqLLM.ToolCall.name(call),
         {:ok, args} when is_map(args) <- Jason.decode(ReqLLM.ToolCall.args_json(call)) do
      {:ok, %ToolCall{id: id, provider_id: id, call_id: id, name: name, args: args}}
    else
      _other -> {:error, :invalid_provider_response}
    end
  end

  defp tool_call(_call), do: {:error, :invalid_provider_response}

  defp message(text, calls, usage, reason, model) do
    Message.assistant(text,
      tool_calls: calls,
      usage_metadata: usage,
      response_metadata: %{provider: model.provider, model: model.model, finish_reason: reason}
    )
  end

  defp usage(usage) when is_map(usage) do
    for key <- @usage_keys,
        value = Map.get(usage, key, Map.get(usage, Atom.to_string(key))),
        is_number(value),
        into: %{},
        do: {key, value}
  end

  defp usage(_usage), do: %{}

  defp with_deadline(opts) do
    deadline = now() + Keyword.get(opts, :timeout, @timeout)
    Keyword.update(opts, :deadline, deadline, &min(&1, deadline))
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp guard(opts) do
    cond do
      opts[:deadline] <= now() -> {:error, :deadline_exceeded}
      is_function(opts[:cancelled?], 0) and opts[:cancelled?].() -> {:error, :cancelled}
      true -> :ok
    end
  end

  defp before_dispatch(model, opts) do
    if callback = opts[:before_dispatch], do: callback.(model), else: :ok
  end

  defp safe_error(reason)
       when reason in [
              :forbidden,
              :invalid_request,
              :invalid_provider_response,
              :provider_unavailable,
              :deadline_exceeded,
              :cancelled,
              :rate_limited,
              :output_limit
            ],
       do: reason

  defp safe_error(%{status: 429}), do: :rate_limited

  defp safe_error(%{status: status}) when status in [401, 403],
    do: :provider_authentication_failed

  defp safe_error(%{reason: :timeout}), do: :provider_timeout
  defp safe_error(%ReqLLM.Error.API.Timeout{}), do: :provider_timeout
  defp safe_error(%DispatchError{reason: reason}), do: safe_error(reason)
  defp safe_error(%{cause: cause}) when not is_nil(cause), do: safe_error(cause)
  defp safe_error({:error, reason}), do: safe_error(reason)

  defp safe_error({wrapper, reason})
       when wrapper in [:http_streaming_failed, :build_request_failed, :provider_build_failed],
       do: safe_error(reason)

  defp safe_error(_reason), do: :provider_unavailable
end
