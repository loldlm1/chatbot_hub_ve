defmodule AgenticAssistantPlatformVe.Usage.EconomicsCalculator do
  @tier_price_fields [
    {"Starter", "starter_monthly_price"},
    {"Growth", "growth_monthly_price"},
    {"Pro", "pro_monthly_price"}
  ]
  @tier_price_atom_fields %{
    "starter_monthly_price" => :starter_monthly_price,
    "growth_monthly_price" => :growth_monthly_price,
    "pro_monthly_price" => :pro_monthly_price
  }

  @default_tier_prices %{
    "Starter" => 150_000_000,
    "Growth" => 300_000_000,
    "Pro" => 500_000_000
  }

  def default_inputs(averages, pricing) do
    %{
      "mean_input_tokens" => optional_observation(averages.mean_input_tokens),
      "mean_output_tokens" => optional_observation(averages.mean_output_tokens),
      "input_price_per_million" => optional_rate(pricing["input_micros_per_million"]),
      "output_price_per_million" => optional_rate(pricing["output_micros_per_million"]),
      "total_messages" => 5_000,
      "margin_benefit_percent" => integer(pricing["margin_benefit_percent"]),
      "starter_monthly_price" => format_micros_decimal(@default_tier_prices["Starter"], 2),
      "growth_monthly_price" => format_micros_decimal(@default_tier_prices["Growth"], 2),
      "pro_monthly_price" => format_micros_decimal(@default_tier_prices["Pro"], 2)
    }
  end

  defp optional_observation(nil), do: ""
  defp optional_observation(value), do: integer(value)

  defp optional_rate(nil), do: ""
  defp optional_rate(rate), do: format_micros_decimal(integer(rate), 5)

  def calculate(attrs) when is_map(attrs) do
    inputs = normalize_inputs(attrs)
    expected_input_tokens = inputs.mean_input_tokens * inputs.total_messages
    expected_output_tokens = inputs.mean_output_tokens * inputs.total_messages

    expected_provider_cost_micros =
      cost_micros(expected_input_tokens, inputs.input_micros_per_million) +
        cost_micros(expected_output_tokens, inputs.output_micros_per_million)

    cost_per_message_micros =
      if inputs.total_messages > 0 do
        ceil_div(expected_provider_cost_micros, inputs.total_messages)
      else
        0
      end

    sell_price_micros =
      apply_benefit(expected_provider_cost_micros, inputs.margin_benefit_percent)

    sell_price_per_message_micros =
      apply_benefit(cost_per_message_micros, inputs.margin_benefit_percent)

    result = %{
      available?: true,
      inputs: inputs,
      expected_input_tokens: expected_input_tokens,
      expected_output_tokens: expected_output_tokens,
      expected_provider_cost_micros: expected_provider_cost_micros,
      sell_price_micros: sell_price_micros,
      expected_benefit_micros: max(sell_price_micros - expected_provider_cost_micros, 0),
      cost_per_message_micros: cost_per_message_micros,
      sell_price_per_message_micros: sell_price_per_message_micros,
      tiers: tier_rows_by_name(inputs.tier_rows),
      tier_rows: inputs.tier_rows
    }

    if observations_available?(attrs) do
      result
    else
      rows =
        Enum.map(
          inputs.tier_rows,
          &Map.merge(&1, %{
            total_messages: nil,
            provider_cost_at_cap_micros: nil,
            expected_benefit_at_cap_micros: nil
          })
        )

      Map.merge(result, %{
        available?: false,
        expected_input_tokens: nil,
        expected_output_tokens: nil,
        expected_provider_cost_micros: nil,
        sell_price_micros: nil,
        expected_benefit_micros: nil,
        cost_per_message_micros: nil,
        sell_price_per_message_micros: nil,
        tiers: tier_rows_by_name(rows),
        tier_rows: rows
      })
    end
  end

  defp observations_available?(attrs) do
    Enum.all?(
      [
        attrs["mean_input_tokens"] || attrs[:mean_input_tokens],
        attrs["mean_output_tokens"] || attrs[:mean_output_tokens]
      ],
      &valid_integer?/1
    ) and
      Enum.all?([fetch_input_price(attrs), fetch_output_price(attrs)], &valid_price?/1)
  end

  defp valid_integer?(value) when is_integer(value), do: value >= 0

  defp valid_integer?(value) when is_binary(value),
    do: match?({n, ""} when n >= 0, Integer.parse(value))

  defp valid_integer?(_), do: false
  defp valid_price?(value) when is_integer(value), do: value >= 0

  defp valid_price?(value) when is_binary(value) do
    case Decimal.parse(String.trim(value)) do
      {decimal, ""} -> Decimal.compare(decimal, Decimal.new(0)) != :lt
      _ -> false
    end
  end

  defp valid_price?(_), do: false

  def input_micros(attrs) when is_map(attrs) do
    price = fetch_input_price(attrs)
    if valid_price?(price), do: price_micros(price)
  end

  def output_micros(attrs) when is_map(attrs) do
    price = fetch_output_price(attrs)
    if valid_price?(price), do: price_micros(price)
  end

  def format_price_per_million(micros), do: format_micros_decimal(integer(micros), 5)

  defp tier_rows(cost_per_message_micros, margin_benefit_percent, tier_prices) do
    sell_price_per_message = apply_benefit(cost_per_message_micros, margin_benefit_percent)

    Enum.map(@tier_price_fields, fn {tier, _field} ->
      monthly_price_micros = Map.fetch!(tier_prices, tier)

      total_messages =
        if sell_price_per_message > 0 do
          div(monthly_price_micros, sell_price_per_message)
        else
          nil
        end

      provider_cost_at_cap =
        if is_integer(total_messages), do: total_messages * cost_per_message_micros, else: nil

      %{
        tier: tier,
        monthly_price_micros: monthly_price_micros,
        total_messages: total_messages,
        provider_cost_at_cap_micros: provider_cost_at_cap,
        expected_benefit_at_cap_micros:
          if(is_integer(provider_cost_at_cap),
            do: max(monthly_price_micros - provider_cost_at_cap, 0),
            else: nil
          ),
        customer_label: if(tier == "Pro", do: "unlimited", else: "metered")
      }
    end)
  end

  defp normalize_inputs(attrs) do
    tier_prices =
      Map.new(@tier_price_fields, fn {tier, field} ->
        {tier, price_micros(attrs[field] || attrs[tier_price_field_atom(field)])}
      end)

    %{
      mean_input_tokens: integer(attrs["mean_input_tokens"] || attrs[:mean_input_tokens]),
      mean_output_tokens: integer(attrs["mean_output_tokens"] || attrs[:mean_output_tokens]),
      input_micros_per_million: attrs |> fetch_input_price() |> price_micros(),
      output_micros_per_million: attrs |> fetch_output_price() |> price_micros(),
      total_messages: integer(attrs["total_messages"] || attrs[:total_messages]),
      margin_benefit_percent:
        integer(attrs["margin_benefit_percent"] || attrs[:margin_benefit_percent]),
      tier_rows:
        tier_rows(
          cost_per_message_micros(attrs),
          integer(attrs["margin_benefit_percent"] || attrs[:margin_benefit_percent]),
          tier_prices
        )
    }
  end

  defp tier_price_field_atom(field) do
    Map.fetch!(@tier_price_atom_fields, field)
  end

  defp cost_per_message_micros(attrs) do
    mean_input_tokens = integer(attrs["mean_input_tokens"] || attrs[:mean_input_tokens])
    mean_output_tokens = integer(attrs["mean_output_tokens"] || attrs[:mean_output_tokens])
    total_messages = integer(attrs["total_messages"] || attrs[:total_messages])

    expected_provider_cost_micros =
      cost_micros(
        mean_input_tokens * total_messages,
        attrs |> fetch_input_price() |> price_micros()
      ) +
        cost_micros(
          mean_output_tokens * total_messages,
          attrs |> fetch_output_price() |> price_micros()
        )

    if total_messages > 0 do
      ceil_div(expected_provider_cost_micros, total_messages)
    else
      0
    end
  end

  defp tier_rows_by_name(rows), do: Map.new(rows, &{&1.tier, Map.delete(&1, :tier)})

  defp fetch_input_price(attrs),
    do:
      attrs["input_price_per_million"] || attrs[:input_price_per_million] ||
        attrs["input_micros_per_million"] || attrs[:input_micros_per_million]

  defp fetch_output_price(attrs),
    do:
      attrs["output_price_per_million"] || attrs[:output_price_per_million] ||
        attrs["output_micros_per_million"] || attrs[:output_micros_per_million]

  defp apply_benefit(cost_micros, percent) do
    ceil_div(cost_micros * (100 + percent), 100)
  end

  defp cost_micros(tokens, micros_per_million) do
    ceil_div(tokens * micros_per_million, 1_000_000)
  end

  defp ceil_div(0, _denominator), do: 0
  defp ceil_div(numerator, denominator), do: div(numerator + denominator - 1, denominator)

  defp integer(value) when is_integer(value) and value >= 0, do: value

  defp integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {parsed, ""} when parsed >= 0 -> parsed
      _other -> 0
    end
  end

  defp integer(_value), do: 0

  defp price_micros(value) when is_integer(value) and value >= 0, do: value

  defp price_micros(value) when is_binary(value) do
    with {decimal, ""} <- Decimal.parse(String.trim(value)),
         :gt_or_eq <- nonnegative_decimal(decimal) do
      decimal
      |> Decimal.mult(Decimal.new(1_000_000))
      |> Decimal.round(0, :half_up)
      |> Decimal.to_integer()
    else
      _other -> 0
    end
  end

  defp price_micros(_value), do: 0

  defp nonnegative_decimal(decimal) do
    case Decimal.compare(decimal, Decimal.new(0)) do
      :lt -> :lt
      _other -> :gt_or_eq
    end
  end

  defp format_micros_decimal(micros, scale) do
    micros
    |> Decimal.new()
    |> Decimal.div(Decimal.new(1_000_000))
    |> Decimal.round(scale)
    |> Decimal.to_string(:normal)
    |> ensure_scale(scale)
  end

  defp ensure_scale(value, scale) do
    case String.split(value, ".", parts: 2) do
      [whole] -> whole <> "." <> String.duplicate("0", scale)
      [whole, fraction] -> whole <> "." <> String.pad_trailing(fraction, scale, "0")
    end
  end
end
