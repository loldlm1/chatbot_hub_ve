defmodule AgenticAssistantPlatformVe.Usage.Pricing do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Usage.PricingScenario

  @default_provider "openrouter"
  @default_model "unconfigured"

  def default_pricing do
    active_or_fallback(@default_provider, @default_model)
  end

  def active_or_fallback(provider, model) do
    case active_scenario(provider, model) do
      %PricingScenario{} = scenario ->
        scenario_pricing(scenario)

      nil ->
        fallback_pricing(provider, model)
    end
  end

  def estimate(provider, model, input_tokens, output_tokens) do
    pricing = active_or_fallback(provider, model)

    %{
      provider: pricing["provider"],
      model: pricing["model"],
      input_tokens: nonnegative(input_tokens),
      output_tokens: nonnegative(output_tokens),
      estimated_cost_micros:
        if(
          is_integer(pricing["input_micros_per_million"]) and
            is_integer(pricing["output_micros_per_million"]),
          do:
            cost_micros(nonnegative(input_tokens), pricing["input_micros_per_million"]) +
              cost_micros(nonnegative(output_tokens), pricing["output_micros_per_million"])
        ),
      pricing: pricing
    }
  end

  def pricing_metadata(pricing) when is_map(pricing) do
    %{
      "pricing_source" => pricing["source"],
      "pricing_scenario_id" => pricing["scenario_id"],
      "pricing_scenario_name" => pricing["scenario_name"],
      "pricing_provider" => pricing["provider"],
      "pricing_model" => pricing["model"],
      "pricing_currency" => pricing["currency"],
      "pricing_input_micros_per_million" => pricing["input_micros_per_million"],
      "pricing_output_micros_per_million" => pricing["output_micros_per_million"]
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp active_scenario(provider, model) do
    PricingScenario
    |> where([scenario], scenario.provider == ^provider_string(provider))
    |> where([scenario], scenario.model == ^model)
    |> where([scenario], scenario.active)
    |> Repo.one()
  rescue
    DBConnection.OwnershipError ->
      nil
  end

  defp scenario_pricing(%PricingScenario{} = scenario) do
    %{
      "source" => "scenario",
      "scenario_id" => scenario.id,
      "scenario_name" => scenario.name,
      "provider" => scenario.provider,
      "model" => scenario.model,
      "currency" => scenario.currency,
      "input_micros_per_million" => scenario.input_micros_per_million,
      "output_micros_per_million" => scenario.output_micros_per_million,
      "margin_benefit_percent" => scenario.margin_benefit_percent
    }
  end

  defp fallback_pricing(provider, model), do: missing_pricing(provider_string(provider), model)

  defp missing_pricing(provider, model) do
    %{
      "source" => "missing",
      "scenario_id" => nil,
      "scenario_name" => nil,
      "provider" => provider,
      "model" => model,
      "currency" => "USD",
      "input_micros_per_million" => nil,
      "output_micros_per_million" => nil,
      "margin_benefit_percent" => 50
    }
  end

  defp cost_micros(tokens, micros_per_million) do
    tokens
    |> Kernel.*(micros_per_million || 0)
    |> Kernel.+(999_999)
    |> div(1_000_000)
  end

  defp nonnegative(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative(_value), do: 0

  defp provider_string(provider) when is_atom(provider), do: Atom.to_string(provider)
  defp provider_string(provider) when is_binary(provider), do: provider
  defp provider_string(provider), do: to_string(provider)
end
