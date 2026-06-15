defmodule AgenticAssistantPlatformVe.Ecommerce.PriceReference do
  @moduledoc false

  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.Ecommerce.Product

  @fields ~w(
    reference_currency
    reference_price
    reference_price_min
    reference_price_max
    exchange_rate
    exchange_rate_updated_at
    price_updated_at
  )

  def merge_product_metadata(metadata, %Product{} = product) do
    metadata = normalize_metadata(metadata)

    case merge_refs(from_metadata(metadata), product_fields(product)) do
      ref when ref == %{} -> metadata
      ref -> Map.put(metadata, "price_reference", ref)
    end
  end

  def from_product_document(%{metadata: metadata}), do: from_metadata(metadata)
  def from_product_document(_product), do: %{}

  def from_live_fact(%LiveFact{} = live_fact) do
    live_fact.metadata
    |> from_metadata()
    |> merge_refs(live_fact_fields(live_fact))
  end

  def from_live_fact(_live_fact), do: %{}

  def for_citation(nil, product), do: from_product_document(product)

  def for_citation(%LiveFact{} = live_fact, product) do
    product
    |> from_product_document()
    |> merge_refs(from_live_fact(live_fact))
    |> maybe_put_updated_at("price_updated_at", live_fact.updated_at)
  end

  def public_map(ref) when is_map(ref) do
    ref
    |> compact()
    |> Map.take(@fields)
  end

  def public_map(_ref), do: %{}

  def reference_price_text(ref) when is_map(ref) do
    cond do
      present?(ref["reference_price"]) ->
        ref["reference_price"]

      present?(ref["reference_price_min"]) and
          ref["reference_price_min"] == ref["reference_price_max"] ->
        ref["reference_price_min"]

      present?(ref["reference_price_min"]) and present?(ref["reference_price_max"]) ->
        "#{ref["reference_price_min"]} - #{ref["reference_price_max"]}"

      present?(ref["reference_price_min"]) ->
        ref["reference_price_min"]

      present?(ref["reference_price_max"]) ->
        ref["reference_price_max"]

      true ->
        nil
    end
  end

  def reference_price_text(_ref), do: nil

  defp from_metadata(metadata) do
    metadata = normalize_metadata(metadata)

    metadata
    |> Map.get("price_reference", %{})
    |> normalize_metadata()
    |> merge_refs(Map.take(metadata, @fields))
  end

  defp product_fields(%Product{} = product) do
    %{
      "reference_currency" => product.reference_currency,
      "reference_price_min" => product.reference_price_min,
      "reference_price_max" => product.reference_price_max,
      "exchange_rate" => product.exchange_rate,
      "exchange_rate_updated_at" => product.exchange_rate_updated_at,
      "price_updated_at" => product.price_updated_at
    }
    |> compact()
  end

  defp live_fact_fields(%LiveFact{} = live_fact) do
    %{
      "reference_currency" => live_fact.reference_currency,
      "reference_price" => live_fact.reference_price,
      "exchange_rate" => live_fact.exchange_rate,
      "exchange_rate_updated_at" => live_fact.exchange_rate_updated_at,
      "price_updated_at" => live_fact.price_updated_at
    }
    |> compact()
  end

  defp merge_refs(base, override) do
    base
    |> normalize_metadata()
    |> Map.merge(normalize_metadata(override))
    |> compact()
  end

  defp maybe_put_updated_at(ref, _key, nil), do: ref

  defp maybe_put_updated_at(ref, key, %DateTime{} = value),
    do: Map.put_new(ref, key, DateTime.to_iso8601(value))

  defp maybe_put_updated_at(ref, _key, _value), do: ref

  defp compact(map) do
    map
    |> normalize_metadata()
    |> Enum.reject(fn {_key, value} -> blank?(value) end)
    |> Map.new(fn {key, value} -> {to_string(key), normalize_value(value)} end)
  end

  defp normalize_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), normalize_value(value)} end)
  end

  defp normalize_metadata(_metadata), do: %{}

  defp normalize_value(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp normalize_value(%Decimal{} = value), do: Decimal.to_string(value, :normal)
  defp normalize_value(value), do: value

  defp present?(value), do: not blank?(value)

  defp blank?(nil), do: true
  defp blank?(""), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: false
end
