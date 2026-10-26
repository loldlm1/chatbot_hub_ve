defmodule AgenticAssistantPlatformVe.Providers.Model do
  @moduledoc """
  BeamWeaver model identity containing tenant/connection references, never secrets.

  Invocation resolves credentials through a trusted, per-call connection resolver.
  This adapter performs transport only; BeamWeaver owns tool execution and iteration.
  Raw BeamWeaver tracing must be disabled before invoking this model.
  """

  @behaviour BeamWeaver.Core.ChatModel
  @behaviour BeamWeaver.Core.LanguageModel

  alias AgenticAssistantPlatformVe.Providers.ReqLLMTransport
  alias AgenticAssistantPlatformVe.Assistant.ExecutionGuard
  alias BeamWeaver.Core.Error
  alias BeamWeaver.Stream.{Envelope, Events}

  @enforce_keys [:tenant_id, :connection_id, :provider, :model]
  defstruct [:tenant_id, :connection_id, :provider, :model]

  @impl true
  def resolve_invocation_model(model, opts) do
    explicit_trace? = opts[:trace] not in [nil, false] or opts[:trace?] not in [nil, false]

    if explicit_trace? or BeamWeaver.Core.ChatModel.trace?(opts),
      do: {:error, :unsafe_trace},
      else: effective_model(model, opts)
  end

  @impl true
  def model_id(%__MODULE__{model: id}), do: id

  @impl true
  def invoke(model, messages, opts) do
    with {:ok, model} <- resolve_invocation_model(model, opts),
         {:ok, opts} <- guarded_options(model, opts) do
      case ReqLLMTransport.invoke(model, messages, opts) do
        {:error, reason} -> {:error, native_error(reason, opts)}
        result -> result
      end
    else
      {:error, reason} -> {:error, native_error(reason, opts)}
    end
  end

  @impl true
  def stream_typed_events(model, messages, opts) do
    with {:ok, model} <- resolve_invocation_model(model, opts),
         {:ok, opts} <- guarded_options(model, opts),
         {:ok, stream} <- ReqLLMTransport.stream(model, messages, opts) do
      {:ok,
       Stream.map(stream, fn
         %Envelope{event: %Events.Error{error: reason} = event} = envelope ->
           %{envelope | event: %{event | error: native_error(reason, opts)}}

         event ->
           event
       end)}
    else
      {:error, reason} -> {:error, native_error(reason, opts)}
    end
  end

  defp native_error(reason, opts) do
    if opts[:native_errors] == true or match?(%{assistant_guard: _}, opts[:context]),
      do: Error.new(reason, "Provider request failed"),
      else: reason
  end

  defp effective_model(model, opts) do
    case opts[:context] do
      %{assistant_guard: handle} -> ExecutionGuard.effective_model(handle, model)
      _ -> {:ok, model}
    end
  end

  defp guarded_options(model, opts) do
    case opts[:context] do
      %{assistant_guard: handle} = context ->
        with {:ok, safety} <-
               ExecutionGuard.options(handle, model,
                 purpose: Map.get(context, :assistant_purpose, :answer)
               ),
             do: {:ok, Keyword.merge(opts, safety)}

      nil ->
        {:ok, opts}

      context when context == %{} ->
        {:ok, opts}

      _ ->
        {:error, :forbidden}
    end
  end
end
