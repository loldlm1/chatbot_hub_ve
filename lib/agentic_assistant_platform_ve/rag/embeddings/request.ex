defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Request do
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @enforce_keys [:tenant_scope, :texts, :model, :dimensions]
  defstruct [:tenant_scope, :texts, :model, :dimensions, metadata: %{}]

  @type t :: %__MODULE__{
          tenant_scope: Scope.t(),
          texts: [String.t()],
          model: String.t(),
          dimensions: pos_integer(),
          metadata: map()
        }

  def new(%Scope{} = scope, attrs) do
    attrs = Map.new(attrs)

    with texts when is_list(texts) and texts != [] <- attrs[:texts] || attrs["texts"],
         true <- Enum.all?(texts, &valid_text?/1),
         model when is_binary(model) and model != "" <- attrs[:model] || attrs["model"],
         dimensions when is_integer(dimensions) and dimensions > 0 <-
           attrs[:dimensions] || attrs["dimensions"] do
      {:ok,
       %__MODULE__{
         tenant_scope: scope,
         texts: Enum.map(texts, &String.trim/1),
         model: model,
         dimensions: dimensions,
         metadata: normalize_metadata(attrs[:metadata] || attrs["metadata"] || %{})
       }}
    else
      _error -> {:error, :invalid_request}
    end
  end

  defp valid_text?(text), do: is_binary(text) and String.trim(text) != ""

  defp normalize_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalize_metadata(_metadata), do: %{}
end
