defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.PricingTest do
  use ExUnit.Case, async: false
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Pricing

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, old)
    end)
  end

  test "unknown pricing never becomes free and every billable bound is explicit" do
    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})
    assert {:error, :pricing_unavailable} = Pricing.quote("synthetic/model", 100, 10)

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => qualification()
    })

    assert {:ok, quote} = Pricing.quote("synthetic/model", 100, 10)
    assert quote.micros == 100 + 20 * 2 + 1_000
    assert quote.max_tokens == 10
    assert quote.provider == "synthetic-provider"

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => Map.delete(qualification(), :charged_output_bound)
    })

    assert {:error, :pricing_unavailable} = Pricing.quote("synthetic/model", 100, 10)
  end

  test "expiry and output/context limits fail closed" do
    q = qualification()

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => q
    })

    assert {:error, :pricing_unavailable} = Pricing.quote("synthetic/model", 1_001, 10)
    assert {:error, :pricing_unavailable} = Pricing.quote("synthetic/model", 100, 11)

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => %{q | valid_until: ~U[2020-01-01 00:00:00Z]}
    })

    assert {:error, :pricing_unavailable} = Pricing.quote("synthetic/model", 100, 10)
  end

  test "tiny positive fees survive ambient Decimal rounding before the final ceiling" do
    q = %{qualification() | completion_usd_per_million: "1e-40", request_usd: "0"}

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => q
    })

    assert {:ok, %{micros: 101}} = Pricing.quote("synthetic/model", 100, 10)
    assert {:error, :unknown_cost} = Pricing.cost_micros("1e99999999")
  end

  defp qualification do
    %{
      provider: "synthetic-provider",
      valid_until: ~U[2099-01-01 00:00:00Z],
      prompt_usd_per_million: "1",
      completion_usd_per_million: "2",
      request_usd: "0.001",
      max_input_tokens: 1_000,
      max_tokens: 10,
      charged_output_bound: 20,
      input_bound: "twice_wire_bytes_plus_1024",
      all_billable_dimensions: "text_only_qualified"
    }
  end
end
