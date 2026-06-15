defmodule AgenticAssistantPlatformVe.LLM.ToolExecutor do
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Ecommerce.PriceReference
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Context
  alias AgenticAssistantPlatformVe.Tenants.Scope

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

  defp get_live_facts(%Scope{} = scope, %{"products" => products}, opts)
       when is_list(products) do
    with {:ok, %ConnectionSetting{} = setting} <- live_facts_setting(opts),
         {:ok, token} <- Ecommerce.resolve_connection_token(scope, setting),
         {:ok, connection} <- Ecommerce.build_connection(scope, setting, token, opts),
         identifiers <- normalize_live_fact_products(products),
         true <- identifiers != [],
         {:ok, live_facts} <- Ecommerce.live_facts(connection, identifiers, opts) do
      {:ok,
       %{
         "facts" =>
           live_facts
           |> Enum.take(5)
           |> Enum.map(&live_fact_public_map/1)
       }}
    else
      {:error, :not_found} -> {:error, Error.invalid_request("Live facts tool is unavailable")}
      {:error, %Error{} = error} -> {:error, error}
      {:error, _reason} -> {:error, Error.invalid_request("Live facts tool is unavailable")}
      false -> {:error, Error.invalid_request("products are required")}
    end
  end

  defp get_live_facts(_scope, _args, _opts),
    do: {:error, Error.invalid_request("products are required")}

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
      "reference_currency" => citation.reference_currency,
      "reference_price" => citation.reference_price,
      "exchange_rate" => citation.exchange_rate,
      "exchange_rate_updated_at" => citation.exchange_rate_updated_at,
      "price_updated_at" => citation.price_updated_at,
      "in_stock" => citation.in_stock,
      "purchasable" => citation.purchasable,
      "facts_source" => citation.facts_source
    }
    |> Enum.reject(fn {_key, value} -> blank_public_value?(value) end)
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
      "price_reference" =>
        PriceReference.public_map(PriceReference.from_product_document(product)),
      "in_stock" => product.in_stock,
      "purchasable" => product.purchasable
    }
    |> Enum.reject(fn {_key, value} -> blank_public_value?(value) end)
    |> Map.new()
  end

  defp normalize_limit(value) when is_integer(value), do: value |> max(1) |> min(5)
  defp normalize_limit(_value), do: 5

  defp live_facts_setting(opts) do
    case Keyword.get(opts, :live_facts) do
      %{setting: %ConnectionSetting{} = setting} -> {:ok, setting}
      [setting: %ConnectionSetting{} = setting] -> {:ok, setting}
      _other -> {:error, :not_found}
    end
  end

  defp normalize_live_fact_products(products) do
    products
    |> Enum.take(5)
    |> Enum.filter(&is_map/1)
    |> Enum.map(fn product ->
      %{
        external_id: product["external_id"] || product[:external_id],
        sku: product["sku"] || product[:sku]
      }
      |> Enum.reject(fn {_key, value} -> not is_binary(value) or String.trim(value) == "" end)
      |> Map.new()
    end)
    |> Enum.reject(&(&1 == %{}))
  end

  defp live_fact_public_map(live_fact) do
    %{
      "external_id" => live_fact.external_id,
      "sku" => live_fact.sku,
      "in_stock" => live_fact.in_stock,
      "purchasable" => live_fact.purchasable,
      "available" => live_fact.available,
      "currency" => live_fact.currency,
      "price" => live_fact.price,
      "price_reference" => PriceReference.public_map(PriceReference.from_live_fact(live_fact)),
      "updated_at" => live_fact.updated_at && DateTime.to_iso8601(live_fact.updated_at)
    }
    |> Enum.reject(fn {_key, value} -> blank_public_value?(value) end)
    |> Map.new()
  end

  defp decimal_to_string(%Decimal{} = decimal), do: Decimal.to_string(decimal, :normal)
  defp decimal_to_string(nil), do: nil
  defp decimal_to_string(value), do: to_string(value)

  defp blank_public_value?(nil), do: true
  defp blank_public_value?(""), do: true
  defp blank_public_value?(value) when is_map(value), do: map_size(value) == 0
  defp blank_public_value?([]), do: true
  defp blank_public_value?(_value), do: false
end
