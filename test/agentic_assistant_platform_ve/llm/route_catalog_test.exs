defmodule AgenticAssistantPlatformVe.LLM.RouteCatalogTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog

  test "keeps explicit provider-owned route ids" do
    assert {:ok, openrouter} = RouteCatalog.fetch("openrouter/openai/gpt-oss-120b")
    assert openrouter.provider == :openrouter
    assert openrouter.model == "openai/gpt-oss-120b"

    assert {:ok, deepseek} = RouteCatalog.fetch("openrouter/deepseek/deepseek-v4-flash")
    assert deepseek.provider == :openrouter
    assert deepseek.model == "deepseek/deepseek-v4-flash"

    assert {:ok, minimax} = RouteCatalog.fetch("openrouter/minimax/minimax-m2.7")
    assert minimax.provider == :openrouter
    assert minimax.model == "minimax/minimax-m2.7"

    assert {:ok, gemini} = RouteCatalog.fetch("openrouter/google/gemini-3.1-flash-lite")
    assert gemini.provider == :openrouter
    assert gemini.model == "google/gemini-3.1-flash-lite"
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
             profile: "none",
             degraded_from_profile: "weighted"
           }

    refute Map.has_key?(attrs.llm_opts[:provider_policy], :ignore)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :max_price)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :order)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :only)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :sort)
  end

  test "uses the route model as the only OpenRouter model on paid routes" do
    assert {:ok, attrs} =
             RouteCatalog.route_attrs("openrouter/openai/gpt-oss-120b",
               openrouter_provider_strategy: "none"
             )

    assert attrs.llm_opts[:models] == ["openai/gpt-oss-120b"]

    assert attrs.llm_opts[:provider_policy][:profile] == "none"
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :preferred_min_throughput)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :sort)
    refute Map.has_key?(attrs.llm_opts[:provider_policy], :ignore)
  end

  test "builds one app-owned OpenRouter route candidate per ordered route" do
    assert {:ok, [primary, secondary, third, fourth, fifth]} =
             RouteCatalog.route_candidate_attrs(
               [
                 "openrouter/deepseek/deepseek-v4-flash",
                 "openrouter/minimax/minimax-m2.7",
                 "openrouter/google/gemini-3.1-flash-lite",
                 "openrouter/openai/gpt-5.4-nano",
                 "openrouter/openai/gpt-oss-120b"
               ],
               openrouter_provider_strategy: "none"
             )

    assert primary.model == "deepseek/deepseek-v4-flash"
    assert primary.models == ["deepseek/deepseek-v4-flash"]
    assert primary.candidate_role == "primary"
    assert primary.llm_opts[:provider_policy][:profile] == "none"
    refute Map.has_key?(primary.llm_opts[:provider_policy], :preferred_min_throughput)

    assert secondary.model == "minimax/minimax-m2.7"
    assert secondary.models == ["minimax/minimax-m2.7"]
    assert secondary.candidate_role == "primary"
    assert secondary.candidate_index == 2

    assert third.model == "google/gemini-3.1-flash-lite"
    assert third.models == ["google/gemini-3.1-flash-lite"]
    assert third.candidate_role == "primary"
    assert third.candidate_index == 3

    assert fourth.model == "openai/gpt-5.4-nano"
    assert fourth.models == ["openai/gpt-5.4-nano"]
    assert fourth.candidate_role == "primary"
    assert fourth.candidate_index == 4

    assert fifth.model == "openai/gpt-oss-120b"
    assert fifth.models == ["openai/gpt-oss-120b"]
    assert fifth.candidate_role == "primary"
    assert fifth.candidate_index == 5

    refute Enum.any?(
             [primary, secondary, third, fourth, fifth],
             &(&1.candidate_role == "model_fallback")
           )
  end

  test "keeps one primary candidate for a single ordered route" do
    assert {:ok, [primary]} =
             RouteCatalog.route_candidate_attrs(["openrouter/openai/gpt-oss-120b"],
               openrouter_provider_strategy: "none"
             )

    assert primary.model == "openai/gpt-oss-120b"
    assert primary.models == ["openai/gpt-oss-120b"]
    assert primary.candidate_role == "primary"
    assert primary.llm_opts[:provider_policy][:profile] == "none"
  end

  test "keeps one primary candidate when provider strategy is unchanged" do
    assert {:ok, [primary]} =
             RouteCatalog.route_candidate_attrs(["openrouter/openai/gpt-oss-120b"],
               openrouter_provider_strategy: "none"
             )

    assert primary.model == "openai/gpt-oss-120b"
    assert primary.models == ["openai/gpt-oss-120b"]
    assert primary.candidate_role == "primary"
    assert primary.llm_opts[:provider_policy][:profile] == "none"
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
      "openrouter/minimax/minimax-m2.7",
      "openrouter/google/gemini-3.1-flash-lite",
      "openrouter/openai/gpt-5.4-nano",
      "openrouter/openai/gpt-oss-120b",
      "openrouter/openai/gpt-oss-20b",
      "openrouter/google/gemma-4-26b-a4b-it",
      "openrouter/google/gemma-4-31b-it"
    ]

    assert {:ok, candidates} = RouteCatalog.route_candidate_attrs(route_ids)

    assert length(candidates) == length(route_ids)
    assert Enum.map(candidates, & &1.candidate_index) == Enum.to_list(1..length(route_ids))
    assert Enum.all?(candidates, &(&1.candidate_role == "primary"))
    assert Enum.all?(candidates, &(&1.models == [&1.model]))
  end

  test "lists route ids and options from validated enabled catalog rows" do
    assert "openrouter/openai/gpt-oss-120b" in RouteCatalog.route_ids()
    assert {"OpenRouter GPT OSS 120B", "openrouter/openai/gpt-oss-120b"} in RouteCatalog.options()
  end

  test "rejects non-validated, disabled, discarded, and unseeded OpenRouter routes" do
    {:ok, pending} =
      OpenRouterCatalog.add_model("example/route-pending", enqueue_validation?: false)

    {:ok, disabled} =
      OpenRouterCatalog.add_model("example/route-disabled", enqueue_validation?: false)

    {:ok, discarded} =
      OpenRouterCatalog.add_model("example/route-discarded", enqueue_validation?: false)

    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(disabled)
    {:ok, %{model: validated}} = OpenRouterCatalog.mark_validated(validating)
    {:ok, disabled} = OpenRouterCatalog.disable_model(validated)
    {:ok, discarded} = OpenRouterCatalog.discard_model(discarded)

    for route_id <- [
          "openrouter/openai/gpt-oss-120b:free",
          "openrouter/unknown/model",
          "openrouter/#{pending.model_id}",
          "openrouter/#{disabled.model_id}",
          "openrouter/#{discarded.model_id}"
        ] do
      assert {:error, %Error{type: :configuration_error}} = RouteCatalog.fetch(route_id)
    end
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
