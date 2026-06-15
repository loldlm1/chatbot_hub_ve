defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Providers.LocalHash do
  @behaviour AgenticAssistantPlatformVe.RAG.Embeddings.Provider

  alias AgenticAssistantPlatformVe.RAG.Embeddings.Error
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Request
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Response

  @provider "local_hash"

  @impl true
  def embed(%Request{} = request, opts) do
    case Keyword.get(opts, :simulate_error) || request.metadata["simulate_error"] do
      nil ->
        vectors = Enum.map(request.texts, &embed_text(&1, request.dimensions))

        Response.new(%{
          vectors: vectors,
          provider: @provider,
          model: request.model,
          dimensions: request.dimensions,
          usage: %{"input_count" => length(request.texts), "network" => false},
          metadata: %{"deterministic" => true, "elixir_native" => true}
        })

      type ->
        {:error, Error.new(type)}
    end
  end

  def embed_text(text, dimensions)
      when is_binary(text) and is_integer(dimensions) and dimensions > 0 do
    text
    |> tokenize()
    |> Enum.reduce(List.duplicate(0.0, dimensions), fn token, vector ->
      index = :erlang.phash2(token, dimensions)
      sign = if :erlang.phash2("sign:" <> token, 2) == 0, do: 1.0, else: -1.0
      weight = token_weight(token)
      List.update_at(vector, index, &(&1 + sign * weight))
    end)
    |> normalize()
  end

  defp tokenize(text) do
    text
    |> String.downcase()
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
    |> Enum.reject(&(String.length(&1) < 2))
  end

  defp token_weight(token) do
    cond do
      String.length(token) >= 8 -> 1.3
      String.length(token) >= 5 -> 1.15
      true -> 1.0
    end
  end

  defp normalize(vector) do
    norm =
      vector
      |> Enum.reduce(0.0, fn value, acc -> acc + value * value end)
      |> :math.sqrt()

    if norm == 0.0 do
      vector
    else
      Enum.map(vector, &(&1 / norm))
    end
  end
end
