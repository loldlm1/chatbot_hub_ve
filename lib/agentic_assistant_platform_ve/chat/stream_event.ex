defmodule AgenticAssistantPlatformVe.Chat.StreamEvent do
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response

  @types ~w(started delta tool_call_delta workflow_progress cancelling completed cancelled failed)a

  @enforce_keys [:type]
  defstruct [:type, :content, :response, :error, metadata: %{}]

  @type t :: %__MODULE__{
          type: atom(),
          content: String.t() | nil,
          response: Response.t() | nil,
          error: Error.t() | nil,
          metadata: map()
        }

  def types, do: @types

  def started(metadata \\ %{}), do: new(:started, metadata: metadata)
  def delta(content, metadata \\ %{}), do: new(:delta, content: content, metadata: metadata)
  def tool_call_delta(metadata \\ %{}), do: new(:tool_call_delta, metadata: metadata)
  def workflow_progress(metadata \\ %{}), do: new(:workflow_progress, metadata: metadata)
  def cancelling(metadata \\ %{}), do: new(:cancelling, metadata: metadata)
  def completed(%Response{} = response), do: new(:completed, response: response)

  def completed(%Response{} = response, metadata),
    do: new(:completed, response: response, metadata: metadata)

  def failed(%Error{} = error), do: new(:failed, error: error)
  def cancelled(metadata \\ %{}), do: new(:cancelled, metadata: metadata)

  def new(type, attrs \\ []) when type in @types do
    attrs = Map.new(attrs)

    %__MODULE__{
      type: type,
      content: normalize_content(attrs[:content] || attrs["content"]),
      response: attrs[:response] || attrs["response"],
      error: attrs[:error] || attrs["error"],
      metadata: normalize_metadata(attrs[:metadata] || attrs["metadata"] || %{})
    }
  end

  defp normalize_content(content) when is_binary(content), do: content
  defp normalize_content(_content), do: nil

  defp normalize_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalize_metadata(_metadata), do: %{}
end
