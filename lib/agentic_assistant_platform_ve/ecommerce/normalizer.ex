defmodule AgenticAssistantPlatformVe.Ecommerce.Normalizer do
  alias AgenticAssistantPlatformVe.Ecommerce.Error
  alias AgenticAssistantPlatformVe.Ecommerce.Health
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.Ecommerce.Policy
  alias AgenticAssistantPlatformVe.Ecommerce.Product
  alias AgenticAssistantPlatformVe.Ecommerce.ProductPage
  alias AgenticAssistantPlatformVe.Ecommerce.Profile

  @contract_version "2026-05-07"

  def contract_version, do: @contract_version

  def normalize_health(%{} = payload) do
    with {:ok, contract_version} <- fetch_contract_version(payload),
         {:ok, status} <- required_string(payload, "status"),
         {:ok, checked_at} <- optional_datetime(payload, "checked_at"),
         {:ok, metadata} <- optional_map(payload, "metadata") do
      {:ok,
       %Health{
         contract_version: contract_version,
         status: status,
         checked_at: checked_at,
         metadata: metadata
       }}
    end
  end

  def normalize_health(_payload), do: {:error, Error.invalid_response(%{expected: "object"})}

  def normalize_profile(%{} = payload) do
    with {:ok, contract_version} <- fetch_contract_version(payload),
         {:ok, store_id} <- required_string(payload, "store_id"),
         {:ok, name} <- required_string(payload, "name"),
         {:ok, metadata} <- optional_map(payload, "metadata") do
      {:ok,
       %Profile{
         contract_version: contract_version,
         store_id: store_id,
         name: name,
         url: optional_string(payload, "url"),
         locale: optional_string(payload, "locale"),
         currency: optional_string(payload, "currency"),
         metadata: metadata
       }}
    end
  end

  def normalize_profile(_payload), do: {:error, Error.invalid_response(%{expected: "object"})}

  def normalize_product(payload, inherited_contract_version \\ nil)

  def normalize_product(%{} = payload, inherited_contract_version) do
    with {:ok, contract_version} <- fetch_contract_version(payload, inherited_contract_version),
         {:ok, external_id} <- required_string(payload, "external_id"),
         {:ok, name} <- required_string(payload, "name"),
         {:ok, status} <- required_string(payload, "status"),
         {:ok, updated_at} <- required_datetime(payload, "updated_at"),
         {:ok, checksum} <- required_string(payload, "checksum"),
         {:ok, metadata} <- optional_map(payload, "metadata"),
         {:ok, price_min} <- optional_decimal_string(payload, "price_min"),
         {:ok, price_max} <- optional_decimal_string(payload, "price_max"),
         {:ok, reference_price_min} <- optional_decimal_string(payload, "reference_price_min"),
         {:ok, reference_price_max} <- optional_decimal_string(payload, "reference_price_max"),
         {:ok, exchange_rate} <- optional_decimal_string(payload, "exchange_rate"),
         {:ok, exchange_rate_updated_at} <-
           optional_datetime(payload, "exchange_rate_updated_at"),
         {:ok, price_updated_at} <- optional_datetime(payload, "price_updated_at"),
         {:ok, popularity_score} <- optional_decimal_string(payload, "popularity_score") do
      {:ok,
       %Product{
         contract_version: contract_version,
         external_id: external_id,
         variant_ids: optional_string_list(payload, "variant_ids"),
         locale: optional_string(payload, "locale"),
         slug: optional_string(payload, "slug"),
         name: name,
         description: optional_string(payload, "description"),
         sku: optional_string(payload, "sku"),
         categories: optional_string_list(payload, "categories"),
         tags: optional_string_list(payload, "tags"),
         options: optional_map_list(payload, "options"),
         status: status,
         purchasable: optional_boolean(payload, "purchasable"),
         in_stock: optional_boolean(payload, "in_stock"),
         currency: optional_string(payload, "currency"),
         price_min: price_min,
         price_max: price_max,
         reference_currency: optional_string(payload, "reference_currency"),
         reference_price_min: reference_price_min,
         reference_price_max: reference_price_max,
         exchange_rate: exchange_rate,
         exchange_rate_updated_at: exchange_rate_updated_at,
         price_updated_at: price_updated_at,
         popularity_score: popularity_score,
         updated_at: updated_at,
         checksum: checksum,
         url: optional_string(payload, "url"),
         image_urls: optional_string_list(payload, "image_urls"),
         metadata: metadata
       }}
    end
  end

  def normalize_product(_payload, _inherited_contract_version),
    do: {:error, Error.invalid_response(%{expected: "object"})}

  def normalize_product_page(%{} = payload) do
    with {:ok, contract_version} <- fetch_contract_version(payload),
         {:ok, product_maps} <- required_list(payload, "products"),
         {:ok, products} <- normalize_products(product_maps, contract_version),
         {:ok, pagination} <- optional_map(payload, "pagination"),
         {:ok, page_size} <- optional_integer(pagination, "page_size"),
         {:ok, total_count} <- optional_integer(pagination, "total_count") do
      {:ok,
       %ProductPage{
         contract_version: contract_version,
         products: products,
         next_cursor: optional_string(pagination, "next_cursor"),
         previous_cursor: optional_string(pagination, "previous_cursor"),
         has_more: optional_boolean(pagination, "has_more") || false,
         page_size: page_size,
         total_count: total_count
       }}
    end
  end

  def normalize_product_page(_payload),
    do: {:error, Error.invalid_response(%{expected: "object"})}

  def normalize_policies(%{} = payload) do
    with {:ok, _contract_version} <- fetch_contract_version(payload),
         {:ok, policies} <- required_list(payload, "policies"),
         {:ok, policies} <- normalize_policy_list(policies) do
      {:ok, policies}
    end
  end

  def normalize_policies(_payload), do: {:error, Error.invalid_response(%{expected: "object"})}

  def normalize_live_facts(%{} = payload) do
    with {:ok, _contract_version} <- fetch_contract_version(payload),
         {:ok, live_facts} <- required_list(payload, "products"),
         {:ok, live_facts} <- normalize_live_fact_list(live_facts) do
      {:ok, live_facts}
    end
  end

  def normalize_live_facts(_payload), do: {:error, Error.invalid_response(%{expected: "object"})}

  def normalize_live_fact_request(products) when is_list(products) do
    products
    |> Enum.reduce_while({:ok, []}, fn product, {:ok, acc} ->
      case normalize_product_identifier(product) do
        {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, products} -> {:ok, Enum.reverse(products)}
      error -> error
    end
  end

  def normalize_live_fact_request(_products),
    do: {:error, Error.malformed_payload(%{field: "products", reason: "must be a list"})}

  defp normalize_products(products, contract_version) do
    products
    |> Enum.reduce_while({:ok, []}, fn product, {:ok, acc} ->
      case normalize_product(product, contract_version) do
        {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, products} -> {:ok, Enum.reverse(products)}
      error -> error
    end
  end

  defp normalize_policy_list(policies) do
    policies
    |> Enum.reduce_while({:ok, []}, fn policy, {:ok, acc} ->
      case normalize_policy(policy) do
        {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, policies} -> {:ok, Enum.reverse(policies)}
      error -> error
    end
  end

  defp normalize_policy(%{} = payload) do
    with {:ok, type} <- required_string(payload, "type"),
         {:ok, title} <- required_string(payload, "title"),
         {:ok, body} <- required_string(payload, "body"),
         {:ok, updated_at} <- optional_datetime(payload, "updated_at"),
         {:ok, metadata} <- optional_map(payload, "metadata") do
      {:ok,
       %Policy{
         type: type,
         title: title,
         body: body,
         url: optional_string(payload, "url"),
         updated_at: updated_at,
         metadata: metadata
       }}
    end
  end

  defp normalize_policy(_payload),
    do: {:error, Error.malformed_payload(%{expected: "policy object"})}

  defp normalize_live_fact_list(live_facts) do
    live_facts
    |> Enum.reduce_while({:ok, []}, fn live_fact, {:ok, acc} ->
      case normalize_live_fact(live_fact) do
        {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, live_facts} -> {:ok, Enum.reverse(live_facts)}
      error -> error
    end
  end

  defp normalize_live_fact(%{} = payload) do
    with {:ok, external_id} <- required_string(payload, "external_id"),
         {:ok, updated_at} <- required_datetime(payload, "updated_at"),
         {:ok, price} <- optional_decimal_string(payload, "price"),
         {:ok, reference_price} <- optional_decimal_string(payload, "reference_price"),
         {:ok, exchange_rate} <- optional_decimal_string(payload, "exchange_rate"),
         {:ok, exchange_rate_updated_at} <-
           optional_datetime(payload, "exchange_rate_updated_at"),
         {:ok, price_updated_at} <- optional_datetime(payload, "price_updated_at"),
         {:ok, metadata} <- optional_map(payload, "metadata"),
         {:ok, available_quantity} <- optional_integer(payload, "available_quantity") do
      {:ok,
       %LiveFact{
         external_id: external_id,
         sku: optional_string(payload, "sku"),
         in_stock: optional_boolean(payload, "in_stock"),
         available_quantity: available_quantity,
         purchasable: optional_boolean(payload, "purchasable"),
         available: optional_boolean(payload, "available"),
         currency: optional_string(payload, "currency"),
         price: price,
         reference_currency: optional_string(payload, "reference_currency"),
         reference_price: reference_price,
         exchange_rate: exchange_rate,
         exchange_rate_updated_at: exchange_rate_updated_at,
         price_updated_at: price_updated_at,
         updated_at: updated_at,
         metadata: metadata
       }}
    end
  end

  defp normalize_live_fact(_payload),
    do: {:error, Error.malformed_payload(%{expected: "live fact object"})}

  defp normalize_product_identifier(product) when is_map(product) do
    external_id =
      optional_string(product, :external_id) || optional_string(product, "external_id")

    sku = optional_string(product, :sku) || optional_string(product, "sku")

    if external_id || sku do
      {:ok, remove_nil_values(%{"external_id" => external_id, "sku" => sku})}
    else
      {:error,
       Error.malformed_payload(%{
         field: "products",
         reason: "each product must include external_id or sku"
       })}
    end
  end

  defp normalize_product_identifier(_product),
    do: {:error, Error.malformed_payload(%{field: "products", reason: "must contain objects"})}

  defp fetch_contract_version(payload, inherited_contract_version \\ nil) do
    contract_version = Map.get(payload, "contract_version") || inherited_contract_version

    cond do
      is_nil(contract_version) ->
        {:error, Error.malformed_payload(%{field: "contract_version", reason: "is required"})}

      contract_version == @contract_version ->
        {:ok, contract_version}

      true ->
        {:error, Error.unsupported_contract_version(contract_version)}
    end
  end

  defp required_string(payload, field) do
    case Map.get(payload, field) do
      value when is_binary(value) ->
        value = String.trim(value)

        if value == "" do
          {:error, Error.malformed_payload(%{field: field, reason: "cannot be blank"})}
        else
          {:ok, value}
        end

      _other ->
        {:error, Error.malformed_payload(%{field: field, reason: "is required"})}
    end
  end

  defp optional_string(payload, field) do
    case Map.get(payload, field) do
      value when is_binary(value) ->
        value = String.trim(value)
        if value == "", do: nil, else: value

      _other ->
        nil
    end
  end

  defp required_datetime(payload, field) do
    case optional_string(payload, field) do
      nil -> {:error, Error.malformed_payload(%{field: field, reason: "is required"})}
      value -> parse_datetime(field, value)
    end
  end

  defp optional_datetime(payload, field) do
    case optional_string(payload, field) do
      nil -> {:ok, nil}
      value -> parse_datetime(field, value)
    end
  end

  defp parse_datetime(field, value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> {:ok, datetime}
      {:error, reason} -> {:error, Error.malformed_payload(%{field: field, reason: reason})}
    end
  end

  defp required_list(payload, field) do
    case Map.get(payload, field) do
      value when is_list(value) -> {:ok, value}
      _other -> {:error, Error.malformed_payload(%{field: field, reason: "must be a list"})}
    end
  end

  defp optional_string_list(payload, field) do
    case Map.get(payload, field) do
      value when is_list(value) -> Enum.filter(value, &is_binary/1)
      _other -> []
    end
  end

  defp optional_map_list(payload, field) do
    case Map.get(payload, field) do
      value when is_list(value) -> Enum.filter(value, &is_map/1)
      _other -> []
    end
  end

  defp optional_map(payload, field) do
    case Map.get(payload, field, %{}) do
      nil -> {:ok, %{}}
      value when is_map(value) -> {:ok, value}
      _other -> {:error, Error.malformed_payload(%{field: field, reason: "must be an object"})}
    end
  end

  defp optional_boolean(payload, field) do
    case Map.get(payload, field) do
      value when is_boolean(value) -> value
      _other -> nil
    end
  end

  defp optional_integer(payload, field) do
    case Map.get(payload, field) do
      nil -> {:ok, nil}
      value when is_integer(value) and value >= 0 -> {:ok, value}
      _other -> {:error, Error.malformed_payload(%{field: field, reason: "must be an integer"})}
    end
  end

  defp optional_decimal_string(payload, field) do
    case Map.get(payload, field) do
      nil -> {:ok, nil}
      value when is_binary(value) -> {:ok, value}
      value when is_integer(value) -> {:ok, Integer.to_string(value)}
      _other -> {:error, Error.malformed_payload(%{field: field, reason: "must be a string"})}
    end
  end

  defp remove_nil_values(map) do
    map
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end
end
