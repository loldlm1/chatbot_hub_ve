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

  @enforce_keys [:tenant_id, :connection_id, :provider, :model]
  defstruct [:tenant_id, :connection_id, :provider, :model]

  @impl true
  def resolve_invocation_model(model, opts) do
    if BeamWeaver.Core.ChatModel.trace?(opts), do: {:error, :unsafe_trace}, else: {:ok, model}
  end

  @impl true
  def model_id(%__MODULE__{model: id}), do: id

  @impl true
  def invoke(model, messages, opts), do: ReqLLMTransport.invoke(model, messages, opts)

  @impl true
  def stream_typed_events(model, messages, opts),
    do: ReqLLMTransport.stream(model, messages, opts)
end
