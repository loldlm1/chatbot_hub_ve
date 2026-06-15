defmodule AgenticAssistantPlatformVe.RAG.Embeddings.ProductText do
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument

  @metadata_allowlist ~w(brand material color gender)

  def build(%ProductDocument{} = product, opts \\ []) do
    max_characters = Keyword.get(opts, :max_characters, max_characters())

    [
      field("Nombre", product.name),
      field("Descripcion", product.description),
      field("SKU", product.sku),
      field("Slug", product.slug),
      field("Categorias", Enum.join(product.categories || [], ", ")),
      field("Etiquetas", Enum.join(product.tags || [], ", ")),
      field("Opciones", options_text(product.options)),
      field("Texto buscable", product.searchable_text),
      field("Metadata", metadata_text(product.metadata))
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
    |> String.slice(0, max_characters)
  end

  def hash(text) when is_binary(text), do: :crypto.hash(:sha256, text)

  defp field(_label, nil), do: nil
  defp field(_label, ""), do: nil
  defp field(label, value), do: "#{label}: #{value}"

  defp options_text(%{"items" => items}) when is_list(items), do: inspect(items, limit: 20)
  defp options_text(options) when is_map(options), do: inspect(options, limit: 20)
  defp options_text(_options), do: nil

  defp metadata_text(metadata) when is_map(metadata) do
    metadata
    |> Map.take(@metadata_allowlist)
    |> case do
      empty when empty == %{} -> nil
      safe_metadata -> inspect(safe_metadata, limit: 20)
    end
  end

  defp metadata_text(_metadata), do: nil

  defp max_characters do
    :agentic_assistant_platform_ve
    |> Application.get_env(:rag, [])
    |> Keyword.get(:max_embedding_text_characters, 2_000)
  end
end
