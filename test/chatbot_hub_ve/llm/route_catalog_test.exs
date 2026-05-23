defmodule ChatbotHubVe.LLM.RouteCatalogTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.RouteCatalog

  test "keeps explicit provider-owned route ids" do
    assert {:ok, openrouter} = RouteCatalog.fetch("openrouter/openai/gpt-oss-120b")
    assert openrouter.provider == :openrouter
    assert openrouter.model == "openai/gpt-oss-120b"

    assert {:ok, cerebras} = RouteCatalog.fetch("cerebras/gpt-oss-120b")
    assert cerebras.provider == :cerebras
    assert cerebras.model == "gpt-oss-120b"
  end

  test "uses production-friendly paid OpenRouter policy" do
    assert {:ok, attrs} = RouteCatalog.route_attrs("openrouter/openai/gpt-oss-120b")

    assert attrs.llm_opts[:provider] == :openrouter
    assert attrs.llm_opts[:models] == ["openai/gpt-oss-120b"]
    refute Keyword.has_key?(attrs.llm_opts, :reasoning)
    assert attrs.llm_opts[:reasoning_policy] == "openrouter_gpt_oss_planner_low"
    assert attrs.llm_opts[:reasoning_effort_overrides] == %{"planner" => "low"}

    assert attrs.llm_opts[:provider_policy] == %{
             allow_fallbacks: true,
             require_parameters: true,
             data_collection: "deny",
             preferred_min_throughput: %{p90: 50},
             order: ["cerebras", "deepinfra", "groq"]
           }

    refute Map.has_key?(attrs.llm_opts[:provider_policy], :max_price)
  end

  test "keeps free OpenRouter routes capped to free providers" do
    assert {:ok, attrs} = RouteCatalog.route_attrs("openrouter/openai/gpt-oss-120b:free")

    assert attrs.llm_opts[:provider_policy][:require_parameters] == true
    assert attrs.llm_opts[:provider_policy][:data_collection] == "deny"
    assert attrs.llm_opts[:provider_policy][:max_price] == %{prompt: 0.0, completion: 0.0}
    assert attrs.llm_opts[:reasoning] == false
    assert attrs.llm_opts[:reasoning_policy] == "disabled_free_route_compatibility"
    assert attrs.llm_opts[:live_qa] == true
  end

  test "normalizes route lists and rejects ambiguous ids" do
    assert RouteCatalog.normalize_route_ids([
             " openrouter/openai/gpt-oss-120b ",
             "openrouter/openai/gpt-oss-120b",
             ""
           ]) == ["openrouter/openai/gpt-oss-120b"]

    assert {:error, %Error{type: :configuration_error}} =
             RouteCatalog.fetch("openai/gpt-oss-120b")
  end
end
