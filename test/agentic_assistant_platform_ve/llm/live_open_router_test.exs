defmodule AgenticAssistantPlatformVe.LLM.LiveOpenRouterTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.LiveOpenRouter
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint

  test "provider profiles are exactly none and weighted" do
    assert LiveOpenRouter.provider_profiles() == ["none", "weighted"]
    assert LiveOpenRouter.provider_strategies() == ["none", "weighted"]
  end

  test "none profile sends hard rules without provider order" do
    policy =
      LiveOpenRouter.paid_provider_policy("openai/gpt-oss-120b", provider_profile: "none")

    assert policy.require_parameters == true
    assert policy.allow_fallbacks == true
    assert policy.data_collection == "deny"
    assert policy.profile == "none"
    refute Map.has_key?(policy, :order)
    refute Map.has_key?(policy, :only)
    refute Map.has_key?(policy, :sort)
  end

  test "weighted profile sends order and only when ranked endpoints exist" do
    model = Repo.get_by!(OpenRouterModel, model_id: "openai/gpt-oss-120b")
    endpoint_fixture(model, "slower", latency_p90_ms: 900)
    endpoint_fixture(model, "faster", latency_p90_ms: 400)

    policy =
      LiveOpenRouter.paid_provider_policy("openai/gpt-oss-120b", provider_profile: "weighted")

    assert policy.profile == "weighted"
    assert policy.order == ["faster", "slower"]
    assert policy.only == ["faster", "slower"]
    refute Map.has_key?(policy, :sort)
  end

  test "weighted profile degrades to none when there are no scored endpoints" do
    policy =
      LiveOpenRouter.paid_provider_policy("openai/gpt-oss-20b", provider_profile: "weighted")

    assert policy.profile == "none"
    assert policy.degraded_from_profile == "weighted"
    refute Map.has_key?(policy, :order)
    refute Map.has_key?(policy, :only)
    refute Map.has_key?(policy, :sort)
  end

  defp endpoint_fixture(%OpenRouterModel{} = model, provider_slug, attrs) do
    attrs =
      Enum.into(attrs, %{
        open_router_model_id: model.id,
        provider_slug: provider_slug,
        supported_parameters: [
          "reasoning",
          "tools",
          "tool_choice",
          "structured_outputs",
          "response_format"
        ],
        prompt_micros_per_million: 100_000,
        completion_micros_per_million: 100_000,
        latency_p90_ms: 500,
        throughput_p90_tokens_per_second: Decimal.new(30),
        eligible: true,
        metadata_snapshot: %{}
      })

    %OpenRouterProviderEndpoint{}
    |> OpenRouterProviderEndpoint.changeset(attrs)
    |> Repo.insert!()
  end
end
