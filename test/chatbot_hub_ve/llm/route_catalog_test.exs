defmodule ChatbotHubVe.LLM.RouteCatalogTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.RouteCatalog

  test "keeps explicit provider-owned route ids" do
    assert {:ok, openrouter} = RouteCatalog.fetch("openrouter/openai/gpt-oss-120b")
    assert openrouter.provider == :openrouter
    assert openrouter.model == "openai/gpt-oss-120b"

    assert {:ok, deepseek} = RouteCatalog.fetch("openrouter/deepseek/deepseek-v4-flash")
    assert deepseek.provider == :openrouter
    assert deepseek.model == "deepseek/deepseek-v4-flash"

    assert {:ok, gemini} = RouteCatalog.fetch("openrouter/google/gemini-3.1-flash-lite")
    assert gemini.provider == :openrouter
    assert gemini.model == "google/gemini-3.1-flash-lite"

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
             sort: %{by: "price", partition: "model"}
           }

    refute Map.has_key?(attrs.llm_opts[:provider_policy], :ignore)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :max_price)
  end

  test "ignores legacy OpenRouter model fallback lists on paid routes" do
    assert {:ok, attrs} =
             RouteCatalog.route_attrs("openrouter/openai/gpt-oss-120b",
               openrouter_model_fallbacks: [
                 "openai/gpt-oss-20b",
                 "google/gemma-4-26b-a4b-it"
               ],
               openrouter_provider_strategy: "capability_only"
             )

    assert attrs.llm_opts[:models] == ["openai/gpt-oss-120b"]

    assert attrs.llm_opts[:provider_policy][:strategy] == "capability_only"
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :preferred_min_throughput)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :sort)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :ignore)
  end

  test "builds one app-owned OpenRouter route candidate per ordered route" do
    assert {:ok, [primary, secondary, third, fourth]} =
             RouteCatalog.route_candidate_attrs(
               [
                 "openrouter/deepseek/deepseek-v4-flash",
                 "openrouter/openai/gpt-5.4-nano",
                 "openrouter/openai/gpt-oss-120b",
                 "openrouter/google/gemini-3.1-flash-lite"
               ],
               openrouter_model_fallbacks: [
                 "openai/gpt-oss-120b",
                 "openai/gpt-oss-20b"
               ],
               openrouter_provider_strategy: "capability_only",
               openrouter_fallback_provider_strategy: "capability_throughput_price"
             )

    assert primary.model == "deepseek/deepseek-v4-flash"
    assert primary.models == ["deepseek/deepseek-v4-flash"]
    assert primary.candidate_role == "primary"
    assert primary.llm_opts[:provider_policy][:strategy] == "capability_only"
    refute Map.has_key?(primary.llm_opts[:provider_policy], :preferred_min_throughput)

    assert secondary.model == "openai/gpt-5.4-nano"
    assert secondary.models == ["openai/gpt-5.4-nano"]
    assert secondary.candidate_role == "primary"
    assert secondary.candidate_index == 2

    assert third.model == "openai/gpt-oss-120b"
    assert third.models == ["openai/gpt-oss-120b"]
    assert third.candidate_role == "primary"
    assert third.candidate_index == 3

    assert fourth.model == "google/gemini-3.1-flash-lite"
    assert fourth.models == ["google/gemini-3.1-flash-lite"]
    assert fourth.candidate_role == "primary"
    assert fourth.candidate_index == 4

    refute Enum.any?(
             [primary, secondary, third, fourth],
             &(&1.candidate_role == "model_fallback")
           )
  end

  test "keeps one primary candidate when legacy fallback policy differs" do
    assert {:ok, [primary]} =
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
    assert primary.candidate_role == "primary"
    assert primary.llm_opts[:provider_policy][:strategy] == "capability_only"
  end

  test "keeps one primary candidate when legacy fallback policy is unchanged" do
    assert {:ok, [primary]} =
             RouteCatalog.route_candidate_attrs(["openrouter/openai/gpt-oss-120b"],
               openrouter_model_fallbacks: [
                 "openai/gpt-oss-120b",
                 "openai/gpt-oss-20b"
               ],
               openrouter_provider_strategy: "capability_only",
               openrouter_fallback_provider_strategy: "capability_only"
             )

    assert primary.model == "openai/gpt-oss-120b"
    assert primary.models == ["openai/gpt-oss-120b"]
    assert primary.candidate_role == "primary"
    assert primary.llm_opts[:provider_policy][:strategy] == "capability_only"
  end

  test "orders two routes as two primary one-model candidates" do
    assert {:ok, [primary, secondary]} =
             RouteCatalog.route_candidate_attrs([
               "openrouter/openai/gpt-oss-120b",
               "openrouter/openai/gpt-oss-20b"
             ])

    assert {primary.candidate_index, primary.candidate_role, primary.models} ==
             {1, "primary", ["openai/gpt-oss-120b"]}

    assert {secondary.candidate_index, secondary.candidate_role, secondary.models} ==
             {2, "primary", ["openai/gpt-oss-20b"]}
  end

  test "supports more than five ordered routes without hidden fallback candidates" do
    route_ids = [
      "openrouter/deepseek/deepseek-v4-flash",
      "openrouter/openai/gpt-5.4-nano",
      "openrouter/openai/gpt-oss-120b",
      "openrouter/openai/gpt-oss-20b",
      "openrouter/google/gemini-3.1-flash-lite",
      "openrouter/google/gemma-4-26b-a4b-it",
      "openrouter/google/gemma-4-31b-it",
      "cerebras/gpt-oss-120b"
    ]

    assert {:ok, candidates} = RouteCatalog.route_candidate_attrs(route_ids)

    assert length(candidates) == length(route_ids)
    assert Enum.map(candidates, & &1.candidate_index) == Enum.to_list(1..length(route_ids))
    assert Enum.all?(candidates, &(&1.candidate_role == "primary"))
    assert Enum.all?(candidates, &(&1.models == [&1.model]))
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
