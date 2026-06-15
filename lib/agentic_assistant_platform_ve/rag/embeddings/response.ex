defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Response do
  @enforce_keys [:vectors, :provider, :model, :dimensions]
  defstruct [:vectors, :provider, :model, :dimensions, usage: %{}, metadata: %{}]

  @type t :: %__MODULE__{
          vectors: [[float()]],
          provider: String.t(),
          model: String.t(),
          dimensions: pos_integer(),
          usage: map(),
          metadata: map()
        }

  def new(attrs) do
    attrs = Map.new(attrs)
    vectors = attrs[:vectors] || attrs["vectors"]
    dimensions = attrs[:dimensions] || attrs["dimensions"]

    with true <- valid_vectors?(vectors, dimensions),
         provider when is_binary(provider) and provider != "" <-
           attrs[:provider] || attrs["provider"],
         model when is_binary(model) and model != "" <- attrs[:model] || attrs["model"] do
      {:ok,
       %__MODULE__{
         vectors: vectors,
         provider: provider,
         model: model,
         dimensions: dimensions,
         usage: attrs[:usage] || attrs["usage"] || %{},
         metadata: attrs[:metadata] || attrs["metadata"] || %{}
       }}
    else
      _error -> {:error, :invalid_response}
    end
  end

  defp valid_vectors?(vectors, dimensions)
       when is_list(vectors) and is_integer(dimensions) and dimensions > 0 do
    Enum.all?(vectors, fn vector ->
      is_list(vector) and length(vector) == dimensions and
        Enum.all?(vector, &(is_float(&1) or is_integer(&1)))
    end)
  end

  defp valid_vectors?(_vectors, _dimensions), do: false
end
