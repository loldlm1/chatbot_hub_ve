defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Request do
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Message
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @enforce_keys [:session_public_id, :messages]
  defstruct [
    :tenant_scope,
    :runtime_scope,
    :session_public_id,
    :model,
    :max_output_tokens,
    messages: [],
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          tenant_scope: Scope.t() | nil,
          runtime_scope: RuntimeScope.t() | nil,
          session_public_id: String.t(),
          messages: [Message.t()],
          model: String.t() | nil,
          max_output_tokens: pos_integer() | nil,
          metadata: map()
        }

  def new(%Scope{} = scope, attrs) do
    attrs = Map.new(attrs)

    with session_public_id when is_binary(session_public_id) and session_public_id != "" <-
           attrs[:session_public_id] || attrs["session_public_id"],
         messages when is_list(messages) and messages != [] <-
           attrs[:messages] || attrs["messages"],
         true <- Enum.all?(messages, &match?(%Message{}, &1)) do
      {:ok,
       %__MODULE__{
         tenant_scope: scope,
         runtime_scope: nil,
         session_public_id: session_public_id,
         messages: messages,
         model: attrs[:model] || attrs["model"],
         max_output_tokens: attrs[:max_output_tokens] || attrs["max_output_tokens"],
         metadata: normalize_metadata(attrs[:metadata] || attrs["metadata"] || %{})
       }}
    else
      _error -> {:error, :invalid_request}
    end
  end

  def new(%RuntimeScope{} = scope, attrs) do
    attrs = Map.new(attrs)

    with session_public_id when is_binary(session_public_id) and session_public_id != "" <-
           attrs[:session_public_id] || attrs["session_public_id"],
         messages when is_list(messages) and messages != [] <-
           attrs[:messages] || attrs["messages"],
         true <- Enum.all?(messages, &match?(%Message{}, &1)) do
      {:ok,
       %__MODULE__{
         tenant_scope: nil,
         runtime_scope: scope,
         session_public_id: session_public_id,
         messages: messages,
         model: attrs[:model] || attrs["model"],
         max_output_tokens: attrs[:max_output_tokens] || attrs["max_output_tokens"],
         metadata: normalize_metadata(attrs[:metadata] || attrs["metadata"] || %{})
       }}
    else
      _error -> {:error, :invalid_request}
    end
  end

  def new!(scope, attrs) do
    case new(scope, attrs) do
      {:ok, request} -> request
      {:error, reason} -> raise ArgumentError, "invalid LLM request: #{inspect(reason)}"
    end
  end

  defp normalize_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalize_metadata(_metadata), do: %{}
end
