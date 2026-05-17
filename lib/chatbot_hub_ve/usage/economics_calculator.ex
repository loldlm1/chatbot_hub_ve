defmodule ChatbotHubVe.Usage.EconomicsCalculator do
  @tier_prices %{
    "Starter" => 150_000_000,
    "Growth" => 300_000_000,
    "Pro" => 500_000_000
  }

  def default_inputs(averages, pricing) do
    %{
      "mean_input_tokens" => integer(averages.mean_input_tokens),
      "mean_output_tokens" => integer(averages.mean_output_tokens),
      "input_micros_per_million" => integer(pricing["input_micros_per_million"]),
      "output_micros_per_million" => integer(pricing["output_micros_per_million"]),
      "total_messages" => 5_000,
      "margin_benefit_percent" => integer(pricing["margin_benefit_percent"])
    }
  end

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

    %{
      inputs: inputs,
      expected_input_tokens: expected_input_tokens,
      expected_output_tokens: expected_output_tokens,
      expected_provider_cost_micros: expected_provider_cost_micros,
      sell_price_micros: sell_price_micros,
      expected_benefit_micros: max(sell_price_micros - expected_provider_cost_micros, 0),
      cost_per_message_micros: cost_per_message_micros,
      sell_price_per_message_micros: sell_price_per_message_micros,
      tiers: tier_rows(cost_per_message_micros, inputs.margin_benefit_percent)
    }
  end

  defp tier_rows(cost_per_message_micros, margin_benefit_percent) do
    sell_price_per_message = apply_benefit(cost_per_message_micros, margin_benefit_percent)

    Map.new(@tier_prices, fn {tier, monthly_price_micros} ->
      total_messages =
        if sell_price_per_message > 0 do
          div(monthly_price_micros, sell_price_per_message)
        else
          nil
        end

      provider_cost_at_cap =
        if is_integer(total_messages), do: total_messages * cost_per_message_micros, else: nil

      {tier,
       %{
         monthly_price_micros: monthly_price_micros,
         total_messages: total_messages,
         provider_cost_at_cap_micros: provider_cost_at_cap,
         expected_benefit_at_cap_micros:
           if(is_integer(provider_cost_at_cap),
             do: max(monthly_price_micros - provider_cost_at_cap, 0),
             else: nil
           ),
         customer_label: if(tier == "Pro", do: "unlimited", else: "metered")
       }}
    end)
  end

  defp normalize_inputs(attrs) do
    %{
      mean_input_tokens: integer(attrs["mean_input_tokens"] || attrs[:mean_input_tokens]),
      mean_output_tokens: integer(attrs["mean_output_tokens"] || attrs[:mean_output_tokens]),
      input_micros_per_million:
        integer(attrs["input_micros_per_million"] || attrs[:input_micros_per_million]),
      output_micros_per_million:
        integer(attrs["output_micros_per_million"] || attrs[:output_micros_per_million]),
      total_messages: integer(attrs["total_messages"] || attrs[:total_messages]),
      margin_benefit_percent:
        integer(attrs["margin_benefit_percent"] || attrs[:margin_benefit_percent])
    }
  end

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
end
