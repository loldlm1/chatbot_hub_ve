defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ChatModel do
  @moduledoc "BeamWeaver's chat contract over one ReqLLM dispatch, with bounded typed streaming."
  @behaviour BeamWeaver.Core.ChatModel
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ProviderError, ReqLLMClient}

  @derive {Inspect, only: [:provider, :model, :reasoning]}
  @enforce_keys [:provider, :model, :auth]
  defstruct [:provider, :model, :auth, :reasoning, client: ReqLLMClient]

  @doc "Builds a descriptor using an already authorized exact account/model selection."
  def new(opts) do
    with provider when provider in [:openai, :openrouter] <- opts[:provider],
         model when is_binary(model) and byte_size(model) in 1..256 <- opts[:model],
         {mode, secret} = auth
         when mode in [:api_key, :oauth] and is_binary(secret) and secret != "" <- opts[:auth],
         true <- mode != :oauth or provider == :openai do
      {:ok,
       %__MODULE__{
         provider: provider,
         model: model,
         auth: auth,
         reasoning: opts[:reasoning],
         client: Keyword.get(opts, :client, ReqLLMClient)
       }}
    else
      _other -> {:error, :invalid_provider_configuration}
    end
  end

  @impl true
  def resolve_invocation_model(model, opts) do
    if Keyword.has_key?(opts, :model), do: {:error, :model_override_forbidden}, else: {:ok, model}
  end

  @impl true
  def invoke(model, messages, opts) do
    with {:ok, stream} <- stream_typed_events(model, messages, opts) do
      Enum.reduce(stream, {:error, :provider_incomplete}, fn
        %{event: %Events.Done{result: message}}, _ -> {:ok, message}
        %{event: %Events.Error{error: reason}}, _ -> {:error, reason}
        _, result -> result
      end)
    end
  end

  @impl true
  def stream_events(model, messages, opts), do: stream_typed_events(model, messages, opts)

  @impl true
  def stream_typed_events(model, messages, opts) do
    with {:ok, context} <- context(messages),
         :ok <- validate_optional_exact(model, opts),
         {:ok, model} <- resolve_invocation_model(model, opts) do
      {:ok, typed_stream(model, context, opts)}
    end
  end

  @impl true
  def stream_exact_typed_events(model, body, opts) do
    with :ok <- validate_exact(model, body, opts),
         {:ok, model} <- resolve_invocation_model(model, opts) do
      {:ok, typed_stream(model, ReqLLM.Context.new(), Keyword.put(opts, :exact_body, body))}
    end
  end

  @doc false
  def validate_exact(model, body, opts \\ []),
    do:
      AgenticAssistantPlatformVe.AgentRuntime.Inference.RequestPolicy.validate(model, body, opts)

  defp validate_optional_exact(model, opts) do
    if Keyword.has_key?(opts, :exact_body),
      do: validate_exact(model, opts[:exact_body], opts),
      else: :ok
  end

  defp typed_stream(model, context, opts) do
    Stream.resource(fn -> start_stream(model, context, opts) end, &next/1, &close/1)
  end

  defp start_stream(model, context, opts) do
    state = %{
      model: model,
      next: nil,
      close: fn -> :ok end,
      status: :streaming,
      text: [],
      calls: [],
      fragments: %{},
      bytes: 0,
      characters: 0,
      tool_bytes: 0,
      usage: %{},
      outcome: :incomplete,
      max_characters: min(Keyword.get(opts, :max_output_characters, 65_536), 65_536),
      max_bytes: min(Keyword.get(opts, :max_output_characters, 65_536) * 4, 262_144)
    }

    case model.client.stream(model, context, request_options(model, opts)) do
      {:ok, events, close} ->
        iterator = fn command ->
          Enumerable.reduce(events, command, fn event, _ -> {:suspend, event} end)
        end

        %{state | next: iterator, close: close}

      {:error, reason} ->
        %{state | status: {:error, ProviderError.classify(reason)}}
    end
  rescue
    _exception ->
      %{
        model: model,
        next: nil,
        close: fn -> :ok end,
        status: {:error, :provider_unavailable},
        outcome: :ineligible
      }
  end

  defp request_options(model, opts) do
    auth =
      case model.auth do
        {:oauth, token} ->
          [auth_mode: :oauth, access_token: token, provider_options: [store: false]]

        {:api_key, key} ->
          [auth_mode: :api_key, api_key: key, provider_options: [store: false]]
      end

    opts
    |> Keyword.take([
      :tools,
      :tool_choice,
      :response_format,
      :test_owner,
      :test_events,
      :exact_body,
      :max_tokens,
      :dispatch_permit,
      :lease
    ])
    |> Keyword.merge(auth)
    |> Keyword.merge(max_retries: 0, retry: false, telemetry: [payloads: :none], trace?: false)
    |> then(fn result ->
      if model.reasoning,
        do: Keyword.put(result, :reasoning_effort, model.reasoning),
        else: result
    end)
    |> then(fn result ->
      if elem(model.auth, 0) == :oauth, do: Keyword.delete(result, :max_tokens), else: result
    end)
  end

  defp next(%{status: {:error, error}} = state),
    do:
      {[envelope(%Events.Error{error: error})],
       %{state | status: :done, outcome: ProviderError.outcome(error)}}

  defp next(%{status: :done} = state), do: {:halt, state}

  defp next(state) do
    case state.next.({:cont, nil}) do
      {:suspended, event, continuation} -> project(event, %{state | next: continuation})
      {:done, _} -> next(%{state | next: nil, status: {:error, :provider_incomplete}})
      {:halted, _} -> next(%{state | next: nil, status: {:error, :provider_cancelled}})
    end
  rescue
    _exception -> next(%{state | status: {:error, :provider_stream_error}})
  catch
    :exit, _ -> next(%{state | status: {:error, :provider_stream_error}})
  end

  defp project(%ReqLLM.StreamEvent{type: :text_delta, data: text}, state) when is_binary(text) do
    if String.valid?(text) and state.characters + String.length(text) <= state.max_characters and
         state.bytes + byte_size(text) <= state.max_bytes do
      {[envelope(%Events.Token{text: text})],
       %{
         state
         | text: [text | state.text],
           bytes: state.bytes + byte_size(text),
           characters: state.characters + String.length(text)
       }}
    else
      next(%{state | status: {:error, :output_limit_exceeded}})
    end
  end

  defp project(%ReqLLM.StreamEvent{type: :usage, data: usage}, state) when is_map(usage) do
    safe =
      usage
      |> Map.take([
        :input_tokens,
        :output_tokens,
        :total_tokens,
        :cached_tokens,
        :reasoning_tokens
      ])
      |> Map.filter(fn {_, value} -> is_integer(value) and value >= 0 end)

    {[], %{state | usage: Map.merge(state.usage, safe)}}
  end

  defp project(
         %ReqLLM.StreamEvent{type: :tool_call_start, data: %{id: id, index: index, name: name}},
         state
       ) do
    if is_integer(index) and index >= 0 and is_binary(id) and byte_size(id) in 1..256 and
         is_binary(name) and byte_size(name) in 1..256 and map_size(state.fragments) < 40 and
         not Map.has_key?(state.fragments, index) and
         not Enum.any?(state.fragments, fn {_, call} -> call.id == id end) do
      chunk = %BeamWeaver.Core.Messages.ToolCallChunk{id: id, index: index, name: name, args: ""}

      {[envelope(%Events.ToolCallChunk{chunk: chunk})],
       %{state | fragments: Map.put(state.fragments, index, %{id: id, name: name})}}
    else
      next(%{state | status: {:error, :invalid_tool_call}})
    end
  end

  defp project(
         %ReqLLM.StreamEvent{type: :tool_call_delta, data: %{index: index, fragment: fragment}},
         state
       ) do
    with %{id: id, name: name} <- state.fragments[index],
         true <-
           is_binary(fragment) and String.valid?(fragment) and
             state.tool_bytes + byte_size(fragment) <= 131_072 do
      chunk = %BeamWeaver.Core.Messages.ToolCallChunk{
        id: id,
        index: index,
        name: name,
        args: fragment
      }

      {[envelope(%Events.ToolCallChunk{chunk: chunk})],
       %{state | tool_bytes: state.tool_bytes + byte_size(fragment)}}
    else
      _ -> next(%{state | status: {:error, :invalid_tool_call}})
    end
  end

  defp project(%ReqLLM.StreamEvent{type: :tool_call, data: data}, state) do
    with {:ok, call} <- tool_call(data),
         true <- length(state.calls) < 40,
         bytes = byte_size(Jason.encode!(call.args)),
         true <- bytes <= 131_072,
         true <-
           Enum.reduce(state.calls, bytes, fn c, sum -> sum + byte_size(Jason.encode!(c.args)) end) <=
             131_072,
         false <- Enum.any?(state.calls, &(&1.id == call.id)) do
      {[], %{state | calls: [call | state.calls]}}
    else
      _other -> next(%{state | status: {:error, :invalid_tool_call}})
    end
  end

  defp project(%ReqLLM.StreamEvent{type: :finish} = event, state) do
    if completed?(state.model, event) do
      message =
        Message.assistant(IO.iodata_to_binary(Enum.reverse(state.text)),
          tool_calls: Enum.reverse(state.calls),
          usage_metadata: state.usage
        )

      {[
         envelope(%Events.Message{message: message}),
         envelope(%Events.Done{result: message, usage: state.usage})
       ], %{state | status: :done, outcome: :completed}}
    else
      next(%{state | status: {:error, :provider_incomplete}})
    end
  end

  defp project(%ReqLLM.StreamEvent{type: :error, data: error}, state),
    do: next(%{state | status: {:error, ProviderError.classify(error)}})

  defp project(%ReqLLM.StreamEvent{type: :cancelled}, state),
    do: next(%{state | status: {:error, :provider_stream_error}})

  # Reasoning text and provider-native payloads are deliberately excluded.
  defp project(%ReqLLM.StreamEvent{}, state), do: {[], state}
  defp project(_, state), do: next(%{state | status: {:error, :invalid_provider_event}})

  defp completed?(%{provider: :openai}, event) do
    event.data[:finish_reason] in [:stop, :tool_calls] and
      get_in(event.metadata, [:provider_meta, "status"]) == "completed"
  end

  defp completed?(_, event), do: event.data[:finish_reason] in [:stop, :tool_calls]

  defp close(state) do
    try do
      if state.next, do: state.next.({:halt, nil})
    after
      if is_function(state.close, 1),
        do: state.close.(state.outcome),
        else: state.close.()
    end
  rescue
    _exception -> :ok
  catch
    :exit, _ -> :ok
  end

  defp envelope(event), do: BeamWeaver.Stream.envelope(event)

  defp context(messages) when is_list(messages) do
    converted = Enum.map(messages, &convert_message/1)
    {:ok, ReqLLM.Context.new(converted)}
  rescue
    _exception -> {:error, :invalid_messages}
  end

  defp context(_), do: {:error, :invalid_messages}

  defp convert_message(%Message{content: parts} = message) when is_list(parts) do
    text =
      Enum.map_join(parts, fn
        %BeamWeaver.Core.ContentBlock.Text{text: text} when is_binary(text) -> text
        %BeamWeaver.Core.ContentBlock.PlainText{text: text} when is_binary(text) -> text
        _ -> raise ArgumentError, "unsupported message content"
      end)

    convert_message(%{message | content: text})
  end

  defp convert_message(%Message{role: role, content: text} = message) when is_binary(text) do
    calls =
      Enum.map(message.tool_calls, fn call ->
        ReqLLM.ToolCall.new(call.id, call.name, Jason.encode!(call.args))
      end)

    %ReqLLM.Message{
      role: role,
      content: [ReqLLM.Message.ContentPart.text(text)],
      name: message.name,
      tool_call_id: message.tool_call_id,
      tool_calls: calls
    }
  end

  defp tool_call(%ReqLLM.ToolCall{type: "function", id: id, function: function}),
    do: validate_tool(id, function.name, function.arguments, %{})

  defp tool_call(%ReqLLM.ToolCall{}), do: {:error, :unsupported_tool}

  defp tool_call(%{id: id, name: name, arguments: args} = call),
    do: validate_tool(id, name, args, Map.get(call, :metadata, %{}))

  defp tool_call(_), do: {:error, :invalid_tool_call}

  defp validate_tool(id, name, args, metadata) do
    with true <- is_binary(id) and byte_size(id) in 1..256,
         true <- is_binary(name) and byte_size(name) in 1..256,
         true <- is_map(metadata) and not Map.has_key?(metadata, :error),
         {:ok, args} <- decode_arguments(args) do
      {:ok, %{id: id, name: name, args: args}}
    else
      _other -> {:error, :invalid_tool_call}
    end
  end

  defp decode_arguments(args) when is_map(args) and not is_struct(args), do: {:ok, args}

  defp decode_arguments(args) when is_binary(args) and byte_size(args) <= 131_072 do
    case Jason.decode(args) do
      {:ok, decoded} when is_map(decoded) -> {:ok, decoded}
      _other -> {:error, :invalid_arguments}
    end
  end

  defp decode_arguments(_), do: {:error, :invalid_arguments}
end
