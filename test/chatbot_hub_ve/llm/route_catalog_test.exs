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
    assert attrs.llm_opts[:reasoning_policy] == "request_metadata"

    assert attrs.llm_opts[:provider_policy] == %{
             allow_fallbacks: true,
             require_parameters: true,
             data_collection: "deny",
             strategy: "capability_throughput_price",
             preferred_min_throughput: %{p90: 50},
             sort: %{by: "price", partition: "model"},
             ignore: ["deepinfra", "nebius", "novita"]
           }

    refute Map.has_key?(attrs.llm_opts[:provider_policy], :max_price)
  end

  test "serializes OpenRouter model fallback lists on paid routes" do
    assert {:ok, attrs} =
             RouteCatalog.route_attrs("openrouter/openai/gpt-oss-120b",
               openrouter_model_fallbacks: [
                 "openai/gpt-oss-20b",
                 "google/gemma-4-26b-a4b-it"
               ],
               openrouter_provider_strategy: "capability_only"
             )

    assert attrs.llm_opts[:models] == [
             "openai/gpt-oss-120b",
             "openai/gpt-oss-20b",
             "google/gemma-4-26b-a4b-it"
           ]

    assert attrs.llm_opts[:provider_policy][:strategy] == "capability_only"
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :preferred_min_throughput)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :sort)
    assert attrs.llm_opts[:provider_policy][:ignore] == ["deepinfra", "nebius", "novita"]
  end

  test "builds app-owned OpenRouter route candidates with per-candidate provider policies" do
    assert {:ok, [primary, fallback]} =
             RouteCatalog.route_candidate_attrs(["openrouter/openai/gpt-5.4-nano"],
               openrouter_model_fallbacks: [
                 "openai/gpt-oss-120b",
                 "openai/gpt-oss-20b"
               ],
               openrouter_provider_strategy: "capability_only",
               openrouter_fallback_provider_strategy: "capability_throughput_price"
             )

    assert primary.model == "openai/gpt-5.4-nano"
    assert primary.models == ["openai/gpt-5.4-nano"]
    assert primary.candidate_role == "primary"
    assert primary.llm_opts[:provider_policy][:strategy] == "capability_only"
    refute Map.has_key?(primary.llm_opts[:provider_policy], :preferred_min_throughput)

    assert fallback.model == "openai/gpt-oss-120b"
    assert fallback.models == ["openai/gpt-oss-120b", "openai/gpt-oss-20b"]
    assert fallback.candidate_role == "model_fallback"
    assert fallback.llm_opts[:provider_policy][:strategy] == "capability_throughput_price"
    assert fallback.llm_opts[:provider_policy][:preferred_min_throughput] == %{p90: 50}
    assert fallback.llm_opts[:provider_policy][:sort] == %{by: "price", partition: "model"}
  end

  test "keeps same-model fallback when the provider policy differs" do
    assert {:ok, [primary, fallback]} =
             RouteCatalog.route_candidate_attrs(["openrouter/openai/gpt-oss-120b"],
               openrouter_model_fallbacks: [
                 "openai/gpt-oss-120b",
                 "openai/gpt-oss-20b"
               ],
               openrouter_provider_strategy: "capability_only",
               openrouter_fallback_provider_strategy: "capability_throughput_price"
             )

    assert primary.model == "openai/gpt-oss-120b"
    assert primary.models == ["openai/gpt-oss-120b"]
    assert primary.llm_opts[:provider_policy][:strategy] == "capability_only"

    assert fallback.model == "openai/gpt-oss-120b"
    assert fallback.models == ["openai/gpt-oss-120b", "openai/gpt-oss-20b"]
    assert fallback.llm_opts[:provider_policy][:strategy] == "capability_throughput_price"
  end

  test "drops same-model fallback when the provider policy is unchanged" do
    assert {:ok, [primary, fallback]} =
             RouteCatalog.route_candidate_attrs(["openrouter/openai/gpt-oss-120b"],
               openrouter_model_fallbacks: [
                 "openai/gpt-oss-120b",
                 "openai/gpt-oss-20b"
               ],
               openrouter_provider_strategy: "capability_only",
               openrouter_fallback_provider_strategy: "capability_only"
             )

    assert primary.model == "openai/gpt-oss-120b"
    assert fallback.model == "openai/gpt-oss-20b"
    assert fallback.models == ["openai/gpt-oss-20b"]
    assert fallback.llm_opts[:provider_policy][:strategy] == "capability_only"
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
