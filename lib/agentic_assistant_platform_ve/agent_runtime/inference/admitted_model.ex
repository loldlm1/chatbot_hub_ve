defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.AdmittedModel do
  @moduledoc "Native BeamWeaver callbacks with fresh fenced admission for every model invocation."
  @behaviour BeamWeaver.Core.ChatModel
  alias AgenticAssistantPlatformVe.AgentRuntime.Lease

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    ChatModel,
    ReqLLMClient,
    Router,
    Settlement
  }

  alias BeamWeaver.Stream.Events

  @derive {Inspect, only: [:input_tokens, :max_tokens]}
  @enforce_keys [:lease]
  defstruct [
    :lease,
    :invocation_id,
    input_tokens: 12_000,
    max_tokens: 2_000,
    max_output_characters: 16_000,
    client: ReqLLMClient
  ]

  @doc "Builds an ephemeral server-owned model; lease capabilities never enter graph state."
  def new(%Lease{} = lease, opts \\ []) do
    %__MODULE__{
      lease: lease,
      invocation_id: Keyword.get(opts, :invocation_id),
      input_tokens: Keyword.get(opts, :input_tokens, 12_000),
      max_tokens: Keyword.get(opts, :max_tokens, 2_000),
      max_output_characters: Keyword.get(opts, :max_output_characters, 16_000),
      client: Keyword.get(opts, :client, ReqLLMClient)
    }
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
    with {:ok, _} <- resolve_invocation_model(model, opts),
         false <- Keyword.has_key?(opts, :exact_body) do
      stream =
        Stream.resource(
          fn -> start(model, messages, opts, model.invocation_id || Ecto.UUID.generate(), 0) end,
          &next/1,
          &close/1
        )

      {:ok, stream}
    else
      true -> {:error, :exact_request_forbidden}
      error -> error
    end
  end

  defp start(model, messages, opts, invocation, attempt) do
    state = %{
      model: model,
      messages: messages,
      opts: opts,
      invocation: invocation,
      attempt: attempt,
      iterator: nil,
      permit: nil,
      emitted: false,
      status: :streaming
    }

    request = %{
      input_tokens: model.input_tokens,
      max_tokens: model.max_tokens,
      invocation_id: invocation
    }

    case Router.prepare(model.lease, request) do
      {:ok, permit} -> start_permit(%{state | permit: permit})
      _ -> %{state | status: {:error, :provider_unavailable}}
    end
  end

  defp start_permit(%{model: model, permit: permit} = state) do
    with {:ok, bridge} <-
           ChatModel.new(
             provider: permit.provider,
             model: permit.model,
             reasoning: permit.reasoning,
             auth: permit.auth,
             client: model.client
           ),
         {:ok, stream} <-
           ChatModel.stream_typed_events(
             bridge,
             state.messages,
             Keyword.merge(state.opts,
               dispatch_permit: permit,
               lease: model.lease,
               max_tokens: model.max_tokens,
               max_output_characters: model.max_output_characters
             )
           ) do
      iterator = fn command ->
        Enumerable.reduce(stream, command, fn event, _ -> {:suspend, event} end)
      end

      %{state | iterator: iterator}
    else
      _ -> reject_prepared(state)
    end
  rescue
    _ -> reject_prepared(state)
  catch
    _, _ -> reject_prepared(state)
  end

  defp reject_prepared(state) do
    Settlement.release_unsent(state.permit)
    %{state | status: {:error, :provider_unavailable}}
  end

  defp next(%{status: :done} = state), do: {:halt, state}

  defp next(%{status: {:error, reason}} = state),
    do: {[BeamWeaver.Stream.envelope(%Events.Error{error: reason})], %{state | status: :done}}

  defp next(state) do
    case state.iterator.({:cont, nil}) do
      {:suspended, %{event: %Events.Error{error: error}} = event, continuation} ->
        state = %{state | iterator: continuation}

        if not state.emitted and state.attempt == 0 and
             error in [:provider_quota, :provider_unavailable, :provider_timeout] do
          close(state)
          next(start(state.model, state.messages, state.opts, state.invocation, 1))
        else
          {[event], %{state | status: :done}}
        end

      {:suspended, event, continuation} ->
        {[event], %{state | iterator: continuation, emitted: true}}

      {status, _} when status in [:done, :halted] ->
        {:halt, %{state | iterator: nil}}
    end
  end

  defp close(state) do
    try do
      if state.iterator, do: state.iterator.({:halt, nil})
    after
      if state.permit, do: Settlement.release_unsent(state.permit)
    end
  end
end
