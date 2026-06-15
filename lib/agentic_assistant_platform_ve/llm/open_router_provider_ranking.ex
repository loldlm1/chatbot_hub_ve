defmodule AgenticAssistantPlatformVe.LLM.OpenRouterProviderRanking do
  @moduledoc """
  Deterministic OpenRouter provider endpoint ranking.

  The weighted profile ranks eligible endpoints with complete pricing,
  p90-latency, and p90-throughput metrics. Eligible endpoints missing one or
  more scoring metrics are appended only when at least one fully scored endpoint
  exists.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint
  alias AgenticAssistantPlatformVe.Repo

  @profiles ~w(none weighted)
  @target_input_micros_per_million Decimal.new(100_000)
  @target_output_micros_per_million Decimal.new(100_000)
  @target_latency_p90_ms Decimal.new(500)
  @target_throughput_p90_tps Decimal.new(30)

  @input_weight Decimal.new("0.25")
  @output_weight Decimal.new("0.25")
  @latency_weight Decimal.new("0.10")
  @throughput_weight Decimal.new("0.40")

  def profiles, do: @profiles

  def normalize_profile(profile) when profile in @profiles, do: profile
  def normalize_profile(:none), do: "none"
  def normalize_profile(:weighted), do: "weighted"
  def normalize_profile(_profile), do: nil

  def rank(endpoints, opts \\ [])

  def rank(endpoints, opts) when is_list(endpoints) do
    normalized =
      endpoints
      |> Enum.map(&normalize_endpoint/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.filter(&(&1.eligible and is_binary(&1.provider_slug) and &1.provider_slug != ""))

    {scorable, missing_metrics} = Enum.split_with(normalized, &scorable?/1)

    scored =
      scorable
      |> Enum.map(&score_endpoint/1)
      |> Enum.sort(&ranked_before?/2)

    ranked_endpoints =
      case scored do
        [] ->
          []

        _scored ->
          scored ++ Enum.sort_by(missing_metrics, & &1.provider_slug)
      end

    %{
      profile: Keyword.get(opts, :profile, "weighted"),
      ranked_endpoints: ranked_endpoints,
      order: Enum.map(ranked_endpoints, & &1.provider_slug),
      only: Enum.map(ranked_endpoints, & &1.provider_slug),
      degraded?: scored == [],
      degraded_reason: if(scored == [], do: "no_scored_endpoints", else: nil)
    }
  end

  def rank(_endpoints, opts), do: rank([], opts)

  def weighted_policy_for_model(model_id, base_policy \\ %{}) when is_binary(model_id) do
    model_id
    |> list_endpoints_for_model()
    |> weighted_policy(base_policy)
  end

  def weighted_policy(endpoints, base_policy \\ %{}) when is_list(endpoints) do
    ranking = rank(endpoints)

    policy =
      if ranking.order == [] do
        base_policy
      else
        base_policy
        |> Map.put(:order, ranking.order)
        |> Map.put(:only, ranking.only)
      end

    {policy, ranking}
  end

  defp list_endpoints_for_model(model_id) do
    OpenRouterProviderEndpoint
    |> join(:inner, [endpoint], model in OpenRouterModel,
      on: model.id == endpoint.open_router_model_id
    )
    |> where([endpoint, model], model.model_id == ^model_id)
    |> where([endpoint, _model], endpoint.eligible == true)
    |> Repo.all()
  rescue
    DBConnection.OwnershipError -> []
  end

  defp normalize_endpoint(%OpenRouterProviderEndpoint{} = endpoint) do
    %{
      provider_slug: endpoint.provider_slug,
      eligible: endpoint.eligible,
      prompt_micros_per_million: endpoint.prompt_micros_per_million,
      completion_micros_per_million: endpoint.completion_micros_per_million,
      latency_p90_ms: endpoint.latency_p90_ms,
      throughput_p90_tokens_per_second: endpoint.throughput_p90_tokens_per_second,
      weighted_score: endpoint.weighted_score,
      score_explanation: nil
    }
  end

  defp normalize_endpoint(%{} = endpoint) do
    %{
      provider_slug: value(endpoint, :provider_slug),
      eligible: value(endpoint, :eligible) == true,
      prompt_micros_per_million: value(endpoint, :prompt_micros_per_million),
      completion_micros_per_million: value(endpoint, :completion_micros_per_million),
      latency_p90_ms: value(endpoint, :latency_p90_ms),
      throughput_p90_tokens_per_second: value(endpoint, :throughput_p90_tokens_per_second),
      weighted_score: value(endpoint, :weighted_score),
      score_explanation: value(endpoint, :score_explanation)
    }
  end

  defp normalize_endpoint(_endpoint), do: nil

  defp scorable?(endpoint) do
    endpoint.provider_slug not in [nil, ""] and
      positive_decimal?(endpoint.prompt_micros_per_million) and
      positive_decimal?(endpoint.completion_micros_per_million) and
      positive_decimal?(endpoint.latency_p90_ms) and
      positive_decimal?(endpoint.throughput_p90_tokens_per_second)
  end

  defp score_endpoint(endpoint) do
    input_price_score =
      ratio_score(@target_input_micros_per_million, decimal!(endpoint.prompt_micros_per_million))

    output_price_score =
      ratio_score(
        @target_output_micros_per_million,
        decimal!(endpoint.completion_micros_per_million)
      )

    latency_score = ratio_score(@target_latency_p90_ms, decimal!(endpoint.latency_p90_ms))

    throughput_score =
      ratio_score(
        decimal!(endpoint.throughput_p90_tokens_per_second),
        @target_throughput_p90_tps
      )

    weighted_score =
      Decimal.new(100)
      |> Decimal.mult(
        Decimal.add(
          Decimal.add(
            Decimal.mult(input_price_score, @input_weight),
            Decimal.mult(output_price_score, @output_weight)
          ),
          Decimal.add(
            Decimal.mult(latency_score, @latency_weight),
            Decimal.mult(throughput_score, @throughput_weight)
          )
        )
      )
      |> Decimal.round(4)

    %{
      endpoint
      | weighted_score: weighted_score,
        score_explanation: %{
          "profile" => "weighted",
          "components" => %{
            "input_price" => decimal_string(input_price_score),
            "output_price" => decimal_string(output_price_score),
            "latency_p90" => decimal_string(latency_score),
            "throughput_p90" => decimal_string(throughput_score)
          },
          "weighted_score" => decimal_string(weighted_score),
          "targets" => %{
            "input_micros_per_million" => Decimal.to_integer(@target_input_micros_per_million),
            "output_micros_per_million" => Decimal.to_integer(@target_output_micros_per_million),
            "latency_p90_ms" => Decimal.to_integer(@target_latency_p90_ms),
            "throughput_p90_tokens_per_second" => decimal_string(@target_throughput_p90_tps)
          }
        }
    }
  end

  defp ratio_score(numerator, denominator) do
    numerator
    |> Decimal.div(denominator)
    |> clamp_unit()
  end

  defp clamp_unit(decimal) do
    cond do
      Decimal.compare(decimal, Decimal.new(0)) == :lt -> Decimal.new(0)
      Decimal.compare(decimal, Decimal.new(1)) == :gt -> Decimal.new(1)
      true -> decimal
    end
  end

  defp positive_decimal?(value) do
    case decimal_value(value) do
      %Decimal{} = decimal -> Decimal.compare(decimal, Decimal.new(0)) == :gt
      nil -> false
    end
  end

  defp decimal!(value), do: decimal_value(value)

  defp decimal_value(%Decimal{} = decimal), do: decimal
  defp decimal_value(value) when is_integer(value), do: Decimal.new(value)
  defp decimal_value(value) when is_float(value), do: Decimal.from_float(value)

  defp decimal_value(value) when is_binary(value) do
    case Decimal.parse(String.trim(value)) do
      {decimal, ""} -> decimal
      _other -> nil
    end
  end

  defp decimal_value(_value), do: nil

  defp ranked_before?(left, right) do
    case Decimal.compare(left.weighted_score, right.weighted_score) do
      :gt -> true
      :lt -> false
      :eq -> left.provider_slug <= right.provider_slug
    end
  end

  defp decimal_string(%Decimal{} = decimal), do: Decimal.to_string(decimal, :normal)

  defp value(map, key) do
    Map.get(map, key) || Map.get(map, to_string(key))
  end
end
