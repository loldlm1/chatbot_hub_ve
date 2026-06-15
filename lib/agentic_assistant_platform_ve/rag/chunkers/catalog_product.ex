defmodule AgenticAssistantPlatformVe.RAG.Chunkers.CatalogProduct do
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Ecommerce.PriceReference
  alias AgenticAssistantPlatformVe.RAG.ChunkText

  @source_type "catalog_product"
  @metadata_allowlist ~w(brand material color gender)

  def build(%ProductDocument{} = product) do
    [
      chunk(product, "identity", identity_content(product)),
      chunk(product, "description", description_content(product)),
      chunk(product, "commerce", commerce_content(product))
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp chunk(%ProductDocument{} = product, kind, content) do
    content = ChunkText.normalize(content)

    if content == "" do
      nil
    else
      %{
        tenant_id: product.tenant_id,
        catalog_product_id: product.id,
        source_type: @source_type,
        source_id: Integer.to_string(product.id),
        chunk_key: "#{@source_type}:#{product.id}:#{kind}",
        chunk_kind: kind,
        chunk_status: "active",
        content: content,
        content_hash: ChunkText.hash(content),
        metadata: metadata(product, kind),
        embedding_status: "pending"
      }
    end
  end

  defp identity_content(%ProductDocument{} = product) do
    [
      field("Producto", product.name),
      field("SKU", product.sku),
      field("Slug", product.slug),
      field("Categorias", join_list(product.categories)),
      field("Etiquetas", join_list(product.tags))
    ]
    |> compact_join()
  end

  defp description_content(%ProductDocument{} = product) do
    [
      field("Producto", product.name),
      field("Descripcion", product.description),
      field("Texto buscable", product.searchable_text),
      field("Metadata", metadata_text(product.metadata))
    ]
    |> compact_join()
  end

  defp commerce_content(%ProductDocument{} = product) do
    [
      field("Producto", product.name),
      field("Opciones", options_text(product.options)),
      field("Comprable", bool_text(product.purchasable)),
      field("En stock", bool_text(product.in_stock)),
      field("Precio", price_text(product)),
      field("Moneda", product.currency),
      field("Precio referencia", reference_price_text(product)),
      field("Tasa referencia", exchange_rate_text(product)),
      field("URL", product.url)
    ]
    |> compact_join()
  end

  defp metadata(%ProductDocument{} = product, kind) do
    %{
      chunk_kind: kind,
      external_id: product.external_id,
      sku: product.sku,
      slug: product.slug,
      in_stock: product.in_stock,
      purchasable: product.purchasable,
      url_present: is_binary(product.url) and product.url != ""
    }
    |> ChunkText.safe_metadata()
  end

  defp metadata_text(metadata) when is_map(metadata) do
    metadata
    |> Map.take(@metadata_allowlist)
    |> case do
      empty when empty == %{} -> nil
      safe_metadata -> inspect(safe_metadata, limit: 20)
    end
  end

  defp metadata_text(_metadata), do: nil

  defp options_text(%{"items" => items}) when is_list(items), do: inspect(items, limit: 20)
  defp options_text(options) when is_map(options), do: inspect(options, limit: 20)
  defp options_text(_options), do: nil

  defp price_text(%ProductDocument{price_min: nil, price_max: nil}), do: nil

  defp price_text(%ProductDocument{price_min: price, price_max: price}) when not is_nil(price),
    do: Decimal.to_string(price)

  defp price_text(%ProductDocument{price_min: min, price_max: max})
       when not is_nil(min) and not is_nil(max),
       do: "#{Decimal.to_string(min)} - #{Decimal.to_string(max)}"

  defp price_text(%ProductDocument{price_min: min}) when not is_nil(min),
    do: Decimal.to_string(min)

  defp price_text(%ProductDocument{price_max: max}) when not is_nil(max),
    do: Decimal.to_string(max)

  defp reference_price_text(%ProductDocument{} = product) do
    ref = PriceReference.from_product_document(product)

    case {ref["reference_currency"], PriceReference.reference_price_text(ref)} do
      {currency, price} when is_binary(currency) and is_binary(price) -> "#{currency} #{price}"
      _other -> nil
    end
  end

  defp exchange_rate_text(%ProductDocument{} = product) do
    ref = PriceReference.from_product_document(product)

    case {product.currency, ref["reference_currency"], ref["exchange_rate"]} do
      {currency, reference_currency, rate}
      when is_binary(currency) and is_binary(reference_currency) and is_binary(rate) ->
        "#{currency} #{rate} por #{reference_currency} 1"

      _other ->
        nil
    end
  end

  defp field(_label, nil), do: nil
  defp field(_label, ""), do: nil
  defp field(label, value), do: "#{label}: #{value}"

  defp join_list(values) when is_list(values), do: Enum.join(values, ", ")
  defp join_list(_values), do: nil

  defp bool_text(nil), do: nil
  defp bool_text(true), do: "si"
  defp bool_text(false), do: "no"

  defp compact_join(fields) do
    fields
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end
end
