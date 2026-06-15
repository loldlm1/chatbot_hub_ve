defmodule AgenticAssistantPlatformVe.Catalog.SearchText do
  alias AgenticAssistantPlatformVe.Ecommerce.Product

  def build(%Product{} = product) do
    [
      product.name,
      product.description,
      product.sku,
      product.slug,
      product.locale,
      product.categories,
      product.tags,
      option_text(product.options)
    ]
    |> List.flatten()
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.join("\n")
  end

  defp option_text(options) when is_list(options) do
    Enum.flat_map(options, fn
      %{"name" => name, "values" => values} -> [name | List.wrap(values)]
      %{name: name, values: values} -> [name | List.wrap(values)]
      option when is_map(option) -> Map.values(option)
      _other -> []
    end)
  end

  defp option_text(_options), do: []
end
