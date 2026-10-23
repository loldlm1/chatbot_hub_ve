defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Response do
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Usage

  @enforce_keys [:content, :provider, :model]
  defstruct [
    :content,
    :provider,
    :model,
    :latency_ms,
    usage: %Usage{},
    metadata: %{},
    tool_calls: []
  ]

  @type t :: %__MODULE__{
          content: String.t(),
          provider: String.t(),
          model: String.t(),
          latency_ms: non_neg_integer() | nil,
          usage: Usage.t(),
          metadata: map(),
          tool_calls: [map()]
        }

  def new(attrs) do
    attrs = Map.new(attrs)

    tool_calls = normalize_tool_calls(attrs[:tool_calls] || attrs["tool_calls"] || [])
    content = normalize_content(attrs[:content] || attrs["content"])

    with true <- valid_content?(content, tool_calls),
         provider when is_binary(provider) and provider != "" <-
           attrs[:provider] || attrs["provider"],
         model when is_binary(model) and model != "" <- attrs[:model] || attrs["model"] do
      {:ok,
       %__MODULE__{
         content: content,
         provider: provider,
         model: model,
         latency_ms: attrs[:latency_ms] || attrs["latency_ms"],
         usage: normalize_usage(attrs[:usage] || attrs["usage"]),
         metadata: normalize_metadata(attrs[:metadata] || attrs["metadata"] || %{}),
         tool_calls: tool_calls
       }}
    else
      _error -> {:error, :invalid_response}
    end
  end

  defp normalize_usage(%Usage{} = usage), do: usage
  defp normalize_usage(usage) when is_map(usage), do: Usage.new(usage)
  defp normalize_usage(_usage), do: %Usage{}

  defp normalize_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalize_metadata(_metadata), do: %{}

  defp normalize_content(content) when is_binary(content), do: String.trim(content)
  defp normalize_content(_content), do: ""

  defp valid_content?(content, tool_calls), do: content != "" or tool_calls != []

  defp normalize_tool_calls(tool_calls) when is_list(tool_calls) do
    Enum.filter(tool_calls, &is_map/1)
  end

  defp normalize_tool_calls(_tool_calls), do: []
end
