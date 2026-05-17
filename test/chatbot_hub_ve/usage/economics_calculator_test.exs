defmodule ChatbotHubVe.Usage.EconomicsCalculatorTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Usage.EconomicsCalculator

  test "calculates sell price and total messages from editable assumptions" do
    result =
      EconomicsCalculator.calculate(%{
        "mean_input_tokens" => 10_000,
        "mean_output_tokens" => 0,
        "input_micros_per_million" => 1_000_000,
        "output_micros_per_million" => 0,
        "total_messages" => 10_000,
        "margin_benefit_percent" => 50
      })

    assert result.expected_provider_cost_micros == 100_000_000
    assert result.sell_price_micros == 150_000_000
    assert result.expected_benefit_micros == 50_000_000
    assert result.tiers["Starter"].total_messages == 10_000
    assert result.tiers["Starter"].expected_benefit_at_cap_micros == 50_000_000
  end
end
