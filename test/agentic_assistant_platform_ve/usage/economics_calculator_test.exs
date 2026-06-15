defmodule AgenticAssistantPlatformVe.Usage.EconomicsCalculatorTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Usage.EconomicsCalculator

  test "calculates sell price and total messages from editable assumptions" do
    result =
      EconomicsCalculator.calculate(%{
        "mean_input_tokens" => 10_000,
        "mean_output_tokens" => 0,
        "input_price_per_million" => "1.00000",
        "output_price_per_million" => "0.00000",
        "total_messages" => 10_000,
        "margin_benefit_percent" => 50,
        "starter_monthly_price" => "150.00",
        "growth_monthly_price" => "300.00",
        "pro_monthly_price" => "500.00"
      })

    assert result.expected_provider_cost_micros == 100_000_000
    assert result.sell_price_micros == 150_000_000
    assert result.expected_benefit_micros == 50_000_000
    assert result.tiers["Starter"].total_messages == 10_000
    assert result.tiers["Starter"].expected_benefit_at_cap_micros == 50_000_000
    assert Enum.map(result.tier_rows, & &1.tier) == ["Starter", "Growth", "Pro"]
  end

  test "formats and parses human-readable decimal provider prices" do
    attrs = %{
      "input_price_per_million" => "0.35000",
      "output_price_per_million" => "0.75000"
    }

    assert EconomicsCalculator.input_micros(attrs) == 350_000
    assert EconomicsCalculator.output_micros(attrs) == 750_000
    assert EconomicsCalculator.format_price_per_million(350_000) == "0.35000"
  end
end
