defmodule ChatbotHubVe.LLM.ToolExecutor do
  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Catalog.ProductDocument
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.RAG
  alias ChatbotHubVe.RAG.Context
  alias ChatbotHubVe.Tenants.Scope

  def execute(scope, name, args, opts \\ [])

  def execute(%Scope{} = scope, name, args, opts) when is_binary(name) and is_map(args) do
    case name do
      "search_products" -> search_products(scope, args, opts)
      "get_product_context" -> get_product_context(scope, args, opts)
      "get_live_facts" -> get_live_facts(scope, args, opts)
      _other -> {:error, Error.invalid_request("Unknown tool")}
    end
  end

  def execute(%Scope{}, _name, _args, _opts),
    do: {:error, Error.invalid_request("Invalid tool call")}

  defp search_products(%Scope{} = scope, %{"query" => query} = args, opts)
       when is_binary(query) do
    limit = normalize_limit(args["limit"])

    with {:ok, %Context{} = context} <-
           RAG.retrieve_products(scope, query, Keyword.put(opts, :top_k, limit)) do
      {:ok,
       %{
         "results" =>
           context.results
           |> Enum.take(limit)
           |> Enum.map(&product_result/1),
         "citations" => Enum.map(context.citations, &citation/1),
         "retrieval_mode" => context.retrieval_mode
       }}
    end
  end

  defp search_products(_scope, _args, _opts),
    do: {:error, Error.invalid_request("query is required")}

  defp get_product_context(%Scope{} = scope, %{"external_id" => external_id}, _opts)
       when is_binary(external_id) do
    scope
    |> Catalog.list_products(catalog_status: "active")
    |> Enum.find(&(&1.external_id == external_id))
    |> case do
      %ProductDocument{} = product -> {:ok, %{"product" => product_public_map(product)}}
      nil -> {:error, Error.invalid_request("Product not found")}
    end
  end

  defp get_product_context(_scope, _args, _opts),
    do: {:error, Error.invalid_request("external_id is required")}

  defp get_live_facts(_scope, _args, opts) do
    if Keyword.get(opts, :live_facts_enabled, false) do
      {:error, Error.invalid_request("Live facts tool requires a grounded runtime context")}
    else
      {:error, Error.invalid_request("Live facts tool is disabled")}
    end
  end

  defp product_result(result) do
    %{
      "score" => Float.round(result.score, 6),
      "retrieval_mode" => result.retrieval_mode,
      "product" => product_public_map(result.product)
    }
  end

  defp citation(citation) do
    %{
      "key" => citation.key,
      "title" => citation.title,
      "url" => citation.url,
      "price" => citation.price,
      "currency" => citation.currency,
      "in_stock" => citation.in_stock,
      "purchasable" => citation.purchasable,
      "facts_source" => citation.facts_source
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp product_public_map(%ProductDocument{} = product) do
    %{
      "external_id" => product.external_id,
      "sku" => product.sku,
      "name" => product.name,
      "description" => product.description,
      "categories" => product.categories || [],
      "url" => product.url,
      "currency" => product.currency,
      "price_min" => decimal_to_string(product.price_min),
      "price_max" => decimal_to_string(product.price_max),
      "in_stock" => product.in_stock,
      "purchasable" => product.purchasable
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp normalize_limit(value) when is_integer(value), do: value |> max(1) |> min(5)
  defp normalize_limit(_value), do: 5

  defp decimal_to_string(%Decimal{} = decimal), do: Decimal.to_string(decimal, :normal)
  defp decimal_to_string(nil), do: nil
  defp decimal_to_string(value), do: to_string(value)
end
