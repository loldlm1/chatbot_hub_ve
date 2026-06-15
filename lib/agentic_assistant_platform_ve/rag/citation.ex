defmodule AgenticAssistantPlatformVe.RAG.Citation do
  alias AgenticAssistantPlatformVe.Ecommerce.PriceReference
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.RAG.ProductResult

  @enforce_keys [:key, :title]
  defstruct [
    :key,
    :title,
    :url,
    :image_url,
    :description_excerpt,
    :store_name,
    :source_store_id,
    :source_label,
    :external_id,
    :sku,
    :facts_source,
    :currency,
    :price,
    :price_ves,
    :price_usd,
    :reference_currency,
    :reference_price,
    :exchange_rate,
    :exchange_rate_updated_at,
    :price_updated_at,
    :in_stock,
    :available,
    :purchasable
  ]

  @type t :: %__MODULE__{
          key: String.t(),
          title: String.t(),
          url: String.t() | nil,
          image_url: String.t() | nil,
          description_excerpt: String.t() | nil,
          store_name: String.t() | nil,
          source_store_id: String.t() | nil,
          source_label: String.t() | nil,
          external_id: String.t() | nil,
          sku: String.t() | nil,
          facts_source: String.t() | nil,
          currency: String.t() | nil,
          price: String.t() | nil,
          price_ves: String.t() | nil,
          price_usd: String.t() | nil,
          reference_currency: String.t() | nil,
          reference_price: String.t() | nil,
          exchange_rate: String.t() | nil,
          exchange_rate_updated_at: String.t() | nil,
          price_updated_at: String.t() | nil,
          in_stock: boolean() | nil,
          available: boolean() | nil,
          purchasable: boolean() | nil
        }

  def from_result(%ProductResult{} = result) do
    product = result.product
    live_fact = result.live_fact
    connection_base_url = connection_base_url(product)
    price_reference = PriceReference.for_citation(live_fact, product)

    %__MODULE__{
      key: result.citation_key || "P?",
      title: product.name,
      url: safe_url(product.url, connection_base_url),
      image_url:
        product.image_urls |> List.wrap() |> List.first() |> safe_url(connection_base_url),
      description_excerpt: ProductDocument.description_excerpt(product),
      store_name: store_name(product),
      source_store_id: source_store_id(product),
      source_label: source_label(product),
      external_id: product.external_id,
      sku: product.sku,
      facts_source: facts_source(live_fact),
      currency: fact_value(live_fact, :currency, product.currency),
      price: fact_price(live_fact, product),
      price_ves:
        price_by_currency(
          "VES",
          fact_value(live_fact, :currency, product.currency),
          fact_price(live_fact, product),
          price_reference
        ),
      price_usd:
        price_by_currency(
          "USD",
          fact_value(live_fact, :currency, product.currency),
          fact_price(live_fact, product),
          price_reference
        ),
      reference_currency: price_reference["reference_currency"],
      reference_price: PriceReference.reference_price_text(price_reference),
      exchange_rate: price_reference["exchange_rate"],
      exchange_rate_updated_at: price_reference["exchange_rate_updated_at"],
      price_updated_at: price_reference["price_updated_at"],
      in_stock: fact_value(live_fact, :in_stock, product.in_stock),
      available: fact_value(live_fact, :available, nil),
      purchasable: fact_value(live_fact, :purchasable, product.purchasable)
    }
  end

  def to_map(%__MODULE__{} = citation) do
    citation
    |> Map.from_struct()
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new(fn {key, value} -> {to_string(key), value} end)
  end

  defp facts_source(nil), do: "catalog"
  defp facts_source(_live_fact), do: "live_facts"

  defp fact_value(nil, _field, fallback), do: fallback
  defp fact_value(live_fact, field, fallback), do: Map.get(live_fact, field) || fallback

  defp fact_price(nil, product) do
    cond do
      not is_nil(product.price_min) and product.price_min == product.price_max ->
        Decimal.to_string(product.price_min)

      not is_nil(product.price_min) and not is_nil(product.price_max) ->
        "#{Decimal.to_string(product.price_min)} - #{Decimal.to_string(product.price_max)}"

      true ->
        nil
    end
  end

  defp fact_price(live_fact, _product), do: live_fact.price

  defp price_by_currency(target_currency, currency, price, price_reference) do
    cond do
      currency == target_currency and present?(price) ->
        "#{target_currency} #{price}"

      price_reference["reference_currency"] == target_currency ->
        case PriceReference.reference_price_text(price_reference) do
          text when is_binary(text) and text != "" -> "#{target_currency} #{text}"
          _other -> nil
        end

      true ->
        nil
    end
  end

  defp connection_base_url(product) do
    case Map.get(product, :ecommerce_connection_setting) do
      %{base_url: base_url} when is_binary(base_url) and base_url != "" -> base_url
      _other -> nil
    end
  end

  defp store_name(%{tenant: %{name: name}}) when is_binary(name) do
    name
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
    |> String.slice(0, 120)
  end

  defp store_name(_product), do: nil

  defp source_store_id(%{ecommerce_connection_setting: %{source_store_id: source_store_id}})
       when is_binary(source_store_id) and source_store_id != "",
       do: String.slice(source_store_id, 0, 160)

  defp source_store_id(_product), do: nil

  defp source_label(product) do
    [store_name(product), source_store_id(product)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> nil
      values -> Enum.join(values, " / ")
    end
  end

  defp safe_url(value, connection_base_url) when is_binary(value) do
    if String.starts_with?(value, ["https://", "http://"]) do
      maybe_use_connection_scheme(value, connection_base_url)
    end
  end

  defp safe_url(_value, _connection_base_url), do: nil

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(value), do: not is_nil(value)

  defp maybe_use_connection_scheme(value, nil), do: value

  defp maybe_use_connection_scheme(value, connection_base_url) do
    url_uri = URI.parse(value)
    base_uri = URI.parse(connection_base_url)

    cond do
      base_uri.scheme not in ["http", "https"] ->
        value

      url_uri.scheme not in ["http", "https"] ->
        nil

      same_store_endpoint?(url_uri, base_uri) ->
        url_uri
        |> Map.put(:scheme, base_uri.scheme)
        |> Map.put(:port, base_uri.port)
        |> URI.to_string()

      true ->
        value
    end
  rescue
    URI.Error -> nil
  end

  defp same_store_endpoint?(%URI{} = url_uri, %URI{} = base_uri) do
    normalize_host(url_uri.host) == normalize_host(base_uri.host) and
      same_port_or_default?(url_uri, base_uri)
  end

  defp normalize_host(host) when is_binary(host), do: String.downcase(host)
  defp normalize_host(_host), do: nil

  defp same_port_or_default?(url_uri, base_uri) do
    url_uri.port == base_uri.port or
      {url_uri.port, base_uri.port} in [{443, 80}, {80, 443}]
  end
end
