defmodule ChatbotHubVe.LLM.Response do
  alias ChatbotHubVe.LLM.Usage

  @enforce_keys [:content, :provider, :model]
  defstruct [:content, :provider, :model, :latency_ms, usage: %Usage{}, metadata: %{}]

  @type t :: %__MODULE__{
          content: String.t(),
          provider: String.t(),
          model: String.t(),
          latency_ms: non_neg_integer() | nil,
          usage: Usage.t(),
          metadata: map()
        }

  def new(attrs) do
    attrs = Map.new(attrs)

    with content when is_binary(content) and content != "" <-
           attrs[:content] || attrs["content"],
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
         metadata: normalize_metadata(attrs[:metadata] || attrs["metadata"] || %{})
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
end
