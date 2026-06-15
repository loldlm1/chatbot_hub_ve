defmodule AgenticAssistantPlatformVe.LLM.OpenRouterProviderRankingTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderRanking

  test "exact target metrics score 100" do
    ranking =
      OpenRouterProviderRanking.rank([
        endpoint("target",
          prompt_micros_per_million: 100_000,
          completion_micros_per_million: 100_000,
          latency_p90_ms: 500,
          throughput_p90_tokens_per_second: Decimal.new(30)
        )
      ])

    assert [ranked] = ranking.ranked_endpoints
    assert Decimal.equal?(ranked.weighted_score, Decimal.new("100.0000"))
    assert ranking.order == ["target"]
    assert ranked.score_explanation["components"]["throughput_p90"] == "1"
  end

  test "cheaper faster and higher throughput components cap at one" do
    ranking =
      OpenRouterProviderRanking.rank([
        endpoint("excellent",
          prompt_micros_per_million: 50_000,
          completion_micros_per_million: 50_000,
          latency_p90_ms: 250,
          throughput_p90_tokens_per_second: Decimal.new(60)
        )
      ])

    assert [ranked] = ranking.ranked_endpoints
    assert Decimal.equal?(ranked.weighted_score, Decimal.new("100.0000"))

    assert ranked.score_explanation["components"] == %{
             "input_price" => "1",
             "output_price" => "1",
             "latency_p90" => "1",
             "throughput_p90" => "1"
           }
  end

  test "sorts scored endpoints by weighted score then appends missing metrics" do
    ranking =
      OpenRouterProviderRanking.rank([
        endpoint("missing", throughput_p90_tokens_per_second: nil),
        endpoint("slower",
          prompt_micros_per_million: 100_000,
          completion_micros_per_million: 100_000,
          latency_p90_ms: 1_000,
          throughput_p90_tokens_per_second: Decimal.new(30)
        ),
        endpoint("best",
          prompt_micros_per_million: 100_000,
          completion_micros_per_million: 100_000,
          latency_p90_ms: 500,
          throughput_p90_tokens_per_second: Decimal.new(30)
        )
      ])

    assert ranking.order == ["best", "slower", "missing"]

    assert Decimal.equal?(
             Enum.at(ranking.ranked_endpoints, 0).weighted_score,
             Decimal.new("100.0000")
           )

    assert Enum.at(ranking.ranked_endpoints, 2).weighted_score == nil
  end

  test "does not include ineligible endpoints in order or only" do
    ranking =
      OpenRouterProviderRanking.rank([
        endpoint("ineligible", eligible: false),
        endpoint("eligible",
          prompt_micros_per_million: 100_000,
          completion_micros_per_million: 100_000,
          latency_p90_ms: 500,
          throughput_p90_tokens_per_second: Decimal.new(30)
        )
      ])

    assert ranking.order == ["eligible"]
    assert ranking.only == ["eligible"]
  end

  test "degrades when no eligible endpoint has all scoring metrics" do
    ranking =
      OpenRouterProviderRanking.rank([
        endpoint("missing", throughput_p90_tokens_per_second: nil),
        endpoint("also-missing", latency_p90_ms: nil)
      ])

    assert ranking.ranked_endpoints == []
    assert ranking.order == []
    assert ranking.only == []
    assert ranking.degraded? == true
    assert ranking.degraded_reason == "no_scored_endpoints"
  end

  defp endpoint(provider_slug, attrs) do
    %{
      provider_slug: provider_slug,
      eligible: Keyword.get(attrs, :eligible, true),
      prompt_micros_per_million: Keyword.get(attrs, :prompt_micros_per_million, 100_000),
      completion_micros_per_million: Keyword.get(attrs, :completion_micros_per_million, 100_000),
      latency_p90_ms: Keyword.get(attrs, :latency_p90_ms, 500),
      throughput_p90_tokens_per_second:
        Keyword.get(attrs, :throughput_p90_tokens_per_second, Decimal.new(30))
    }
  end
end
