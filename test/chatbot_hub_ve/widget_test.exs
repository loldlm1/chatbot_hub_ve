defmodule ChatbotHubVe.WidgetTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Widget
  alias ChatbotHubVe.Widget.Settings

  describe "settings" do
    test "get_or_create_settings/1 creates deterministic defaults" do
      scope = scope_fixture()

      assert {:ok, %Settings{} = settings} = Widget.get_or_create_settings(scope)
      assert settings.tenant_id == scope.tenant_id
      assert settings.enabled
      assert settings.position == "bottom_right"
      assert settings.primary_color == "#0F8FA3"
      assert settings.launcher_label == "Asistente IA"
      assert settings.locale == "es-VE"
      assert settings.llm_mode == "fake"
      assert settings.runtime_profile == "demo"
      assert settings.live_llm_model == "openai/gpt-oss-120b:free"
      assert settings.workflow_contract == "planned_answer"
      assert settings.live_llm_routes == ["openrouter/openai/gpt-oss-120b:free"]
      assert settings.live_llm_daily_attempt_limit == 3
      assert settings.prompt_budget_mode == nil
      assert settings.planner_reasoning_effort == "medium"
      assert settings.final_answer_reasoning_min_effort == "medium"
      assert settings.final_answer_reasoning_max_effort == "high"
      assert settings.llm_response_retry_budget == 1
      assert settings.max_native_tool_rounds == 3
      assert Settings.live_llm_routes_max() == 10

      assert settings.openrouter_model_fallbacks == [
               "openai/gpt-oss-120b",
               "openai/gpt-oss-20b",
               "google/gemma-4-26b-a4b-it"
             ]

      assert settings.openrouter_provider_strategy == "capability_throughput_price"
      assert settings.openrouter_fallback_provider_strategy == "capability_throughput_price"
      assert Widget.effective_prompt_budget_mode(settings) == "8k"

      assert {:ok, same_settings} = Widget.get_or_create_settings(scope)
      assert same_settings.id == settings.id
    end

    test "update_settings/3 updates safe widget fields" do
      scope = scope_fixture()
      {:ok, settings} = Widget.get_or_create_settings(scope)

      assert {:ok, updated} =
               Widget.update_settings(scope, settings, %{
                 enabled: false,
                 position: "bottom_left",
                 primary_color: "#1f7a5a",
                 launcher_label: "Soporte",
                 welcome_message: "Hola, dime que necesitas.",
                 input_placeholder: "Pregunta sobre productos...",
                 suggested_prompts: ["Tienen delivery?", "Busco zapatos"],
                 avatar_url: "https://cdn.example.com/avatar.png",
                 workflow_contract: "planned_answer",
                 prompt_budget_mode: "16k",
                 planner_reasoning_effort: "high",
                 final_answer_reasoning_min_effort: "low",
                 final_answer_reasoning_max_effort: "high",
                 llm_response_retry_budget: 0,
                 max_native_tool_rounds: 3,
                 openrouter_model_fallbacks: [
                   "openai/gpt-oss-20b",
                   "google/gemma-4-26b-a4b-it"
                 ],
                 openrouter_provider_strategy: "capability_only",
                 openrouter_fallback_provider_strategy: "capability_throughput_price",
                 live_llm_routes: ["openrouter/google/gemma-4-26b-a4b-it:free"],
                 live_llm_daily_attempt_limit: 25
               })

      refute updated.enabled
      assert updated.position == "bottom_left"
      assert updated.primary_color == "#1F7A5A"
      assert updated.launcher_label == "Soporte"
      assert updated.suggested_prompts == ["Tienen delivery?", "Busco zapatos"]
      assert updated.avatar_url == "https://cdn.example.com/avatar.png"
      assert updated.llm_mode == "live_openrouter"
      assert updated.runtime_profile == "live_production_like"
      assert updated.live_llm_model == "google/gemma-4-26b-a4b-it:free"
      assert updated.workflow_contract == "planned_answer"
      assert updated.prompt_budget_mode == "16k"
      assert updated.planner_reasoning_effort == "high"
      assert updated.final_answer_reasoning_min_effort == "low"
      assert updated.final_answer_reasoning_max_effort == "high"
      assert updated.llm_response_retry_budget == 0
      assert updated.max_native_tool_rounds == 3

      assert updated.openrouter_model_fallbacks == [
               "openai/gpt-oss-20b",
               "google/gemma-4-26b-a4b-it"
             ]

      assert updated.openrouter_provider_strategy == "capability_only"
      assert updated.openrouter_fallback_provider_strategy == "capability_throughput_price"
      assert updated.live_llm_routes == ["openrouter/google/gemma-4-26b-a4b-it:free"]
      assert updated.live_llm_daily_attempt_limit == 25
    end

    test "validates colors, positions, prompts, avatar urls, and live LLM settings" do
      scope = scope_fixture()
      {:ok, settings} = Widget.get_or_create_settings(scope)

      assert {:error, changeset} =
               Widget.update_settings(scope, settings, %{
                 position: "top_right",
                 primary_color: "orange",
                 suggested_prompts: [
                   "Uno",
                   "Dos",
                   "Tres",
                   "Cuatro",
                   "Cinco"
                 ],
                 avatar_url: "http://cdn.example.com/avatar.png",
                 workflow_contract: "paid",
                 prompt_budget_mode: "64k",
                 planner_reasoning_effort: "xhigh",
                 final_answer_reasoning_min_effort: "high",
                 final_answer_reasoning_max_effort: "medium",
                 llm_response_retry_budget: 3,
                 max_native_tool_rounds: 4,
                 openrouter_model_fallbacks: ["auto"],
                 openrouter_provider_strategy: "fastest",
                 openrouter_fallback_provider_strategy: "slowest",
                 live_llm_routes: ["missing/provider-model"],
                 live_llm_daily_attempt_limit: 0
               })

      assert "is invalid" in errors_on(changeset).position
      assert "has invalid format" in errors_on(changeset).primary_color
      assert "must include at most 4 prompts" in errors_on(changeset).suggested_prompts
      assert "must be an https URL" in errors_on(changeset).avatar_url
      assert "is invalid" in errors_on(changeset).workflow_contract
      assert "is invalid" in errors_on(changeset).prompt_budget_mode
      assert "is invalid" in errors_on(changeset).planner_reasoning_effort

      assert "must be less than or equal to max effort" in errors_on(changeset).final_answer_reasoning_min_effort

      assert "has an invalid entry" in errors_on(changeset).openrouter_model_fallbacks
      assert "is invalid" in errors_on(changeset).openrouter_provider_strategy
      assert "is invalid" in errors_on(changeset).openrouter_fallback_provider_strategy
      assert "has an invalid entry" in errors_on(changeset).live_llm_routes

      assert "must be less than or equal to 2" in errors_on(changeset).llm_response_retry_budget
      assert "must be less than or equal to 3" in errors_on(changeset).max_native_tool_rounds

      assert "must be greater than or equal to 1" in errors_on(changeset).live_llm_daily_attempt_limit
    end

    test "accepts up to ten ordered live LLM routes" do
      scope = scope_fixture()
      {:ok, settings} = Widget.get_or_create_settings(scope)

      ten_routes = [
        "openrouter/deepseek/deepseek-v4-flash",
        "openrouter/openai/gpt-5.4-nano",
        "openrouter/openai/gpt-oss-120b",
        "openrouter/openai/gpt-oss-20b",
        "openrouter/google/gemini-3.1-flash-lite",
        "openrouter/google/gemma-4-26b-a4b-it",
        "openrouter/google/gemma-4-31b-it",
        "cerebras/gpt-oss-120b",
        "openrouter/google/gemma-4-26b-a4b-it:free",
        "openrouter/openai/gpt-oss-120b:free"
      ]

      assert {:ok, updated} =
               Widget.update_settings(scope, settings, %{
                 workflow_contract: "planned_answer",
                 live_llm_routes: ten_routes
               })

      assert updated.live_llm_routes == ten_routes

      eleven_routes = ten_routes ++ ["openrouter/openai/gpt-oss-20b:free"]

      assert {:error, changeset} =
               Widget.update_settings(scope, updated, %{live_llm_routes: eleven_routes})

      assert "should have at most 10 item(s)" in errors_on(changeset).live_llm_routes
    end

    test "dedupes ordered live LLM routes while preserving first occurrence order" do
      scope = scope_fixture()
      {:ok, settings} = Widget.get_or_create_settings(scope)

      assert {:ok, updated} =
               Widget.update_settings(scope, settings, %{
                 workflow_contract: "planned_answer",
                 live_llm_routes: [
                   "openrouter/openai/gpt-oss-120b",
                   "openrouter/google/gemini-3.1-flash-lite",
                   "openrouter/openai/gpt-oss-120b",
                   "openrouter/deepseek/deepseek-v4-flash"
                 ]
               })

      assert updated.live_llm_routes == [
               "openrouter/openai/gpt-oss-120b",
               "openrouter/google/gemini-3.1-flash-lite",
               "openrouter/deepseek/deepseek-v4-flash"
             ]
    end

    test "update_settings/3 enforces tenant isolation" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      {:ok, settings_a} = Widget.get_or_create_settings(scope_a)

      assert {:error, :not_found} =
               Widget.update_settings(scope_b, settings_a, %{launcher_label: "Wrong tenant"})

      assert Widget.get_settings(scope_a).launcher_label == "Asistente IA"
    end

    test "public_config/1 excludes internal ids and metadata" do
      scope = scope_fixture()
      widget_settings_fixture(scope, metadata: %{"private" => "hidden"})

      assert {:ok, config} = Widget.public_config(scope)
      assert config.launcher_label == "Asistente IA"

      assert config.suggested_prompts == [
               "Busco un producto especifico",
               "Que opciones me recomiendas?",
               "Necesito saber disponibilidad"
             ]

      refute Map.has_key?(config, :id)
      refute Map.has_key?(config, :tenant_id)
      refute Map.has_key?(config, :metadata)
      refute Map.has_key?(config, :llm_mode)
      refute Map.has_key?(config, :runtime_profile)
      refute Map.has_key?(config, :live_llm_model)
      refute Map.has_key?(config, :workflow_contract)
      refute Map.has_key?(config, :live_llm_routes)
      refute Map.has_key?(config, :live_llm_daily_attempt_limit)
      refute Map.has_key?(config, :planner_reasoning_effort)
      refute Map.has_key?(config, :llm_response_retry_budget)
      refute Map.has_key?(config, :max_native_tool_rounds)
      refute Map.has_key?(config, :openrouter_model_fallbacks)
    end

    test "chat_response_attrs/1 routes fake mode explicitly" do
      scope = scope_fixture()

      assert {:ok, attrs} = Widget.chat_response_attrs(scope)
      assert attrs[:model] == "fake:test"
      assert attrs[:workflow_contract] == "planned_answer"
      assert attrs[:prompt_budget_mode] == "8k"
      assert attrs[:llm_opts] == [provider: :fake, workflow_contract: "planned_answer"]
    end

    test "chat_response_attrs/1 builds strict live OpenRouter Free-model attrs" do
      scope = scope_fixture()

      widget_settings_fixture(scope,
        workflow_contract: "planned_answer",
        prompt_budget_mode: "32k",
        live_llm_routes: ["openrouter/google/gemma-4-26b-a4b-it:free"],
        live_llm_daily_attempt_limit: 10
      )

      assert {:ok, attrs} = Widget.chat_response_attrs(scope)
      assert attrs[:model] == "google/gemma-4-26b-a4b-it:free"
      assert attrs[:llm_opts][:provider] == :openrouter
      assert attrs[:llm_opts][:models] == ["google/gemma-4-26b-a4b-it:free"]
      assert attrs[:llm_opts][:reasoning] == false
      assert attrs[:llm_opts][:live_qa] == true
      assert attrs[:llm_opts][:max_attempts] == 1
      assert attrs[:llm_opts][:workflow_contract] == "planned_answer"
      assert attrs[:llm_opts][:route_ids] == ["openrouter/google/gemma-4-26b-a4b-it:free"]
      assert attrs[:llm_opts][:live_qa_daily_attempt_limit] == 10
      assert attrs[:llm_opts][:provider_policy][:require_parameters] == true
      assert attrs[:llm_opts][:provider_policy][:data_collection] == "deny"
      assert attrs[:prompt_budget_mode] == "32k"

      assert get_in(attrs, [:llm_opts, :provider_policy, :max_price]) == %{
               prompt: 0.0,
               completion: 0.0
             }
    end

    test "chat_response_attrs/1 builds paid OpenRouter attrs without price admission caps" do
      scope = scope_fixture()

      widget_settings_fixture(scope,
        workflow_contract: "planned_answer",
        live_llm_routes: ["openrouter/openai/gpt-oss-120b"]
      )

      assert {:ok, attrs} = Widget.chat_response_attrs(scope)
      assert attrs[:model] == "openai/gpt-oss-120b"
      assert attrs[:llm_opts][:provider] == :openrouter

      assert attrs[:llm_opts][:models] == ["openai/gpt-oss-120b"]

      refute Keyword.has_key?(attrs[:llm_opts], :reasoning)
      assert attrs[:llm_opts][:reasoning_policy] == "tenant_phase_reasoning"
      assert attrs[:llm_opts][:reasoning_effort_overrides] == %{"planner" => "medium"}
      assert attrs[:llm_opts][:final_answer_reasoning_min_effort] == "medium"
      assert attrs[:llm_opts][:final_answer_reasoning_max_effort] == "high"
      assert attrs[:llm_opts][:llm_response_retry_budget] == 1
      assert attrs[:llm_opts][:max_native_tool_rounds] == 3
      assert attrs[:llm_opts][:native_tool_orchestration] == true
      refute Keyword.has_key?(attrs[:llm_opts], :openrouter_model_fallbacks)

      assert attrs[:llm_opts][:openrouter_provider_strategy] ==
               "capability_throughput_price"

      assert attrs[:llm_opts][:openrouter_fallback_provider_strategy] ==
               "capability_throughput_price"

      assert attrs[:llm_opts][:provider_policy][:require_parameters] == true
      assert attrs[:llm_opts][:provider_policy][:allow_fallbacks] == true
      assert attrs[:llm_opts][:provider_policy][:data_collection] == "deny"
      assert attrs[:llm_opts][:provider_policy][:sort] == %{by: "price", partition: "model"}
      assert attrs[:llm_opts][:provider_policy][:preferred_min_throughput] == %{p90: 50}
      refute Map.has_key?(attrs[:llm_opts][:provider_policy], :ignore)
      refute Map.has_key?(attrs[:llm_opts][:provider_policy], :order)
      refute Map.has_key?(attrs[:llm_opts][:provider_policy], :max_price)
      refute Map.has_key?(attrs[:llm_opts][:provider_policy], :preferred_latency)
      refute Map.has_key?(attrs[:llm_opts][:provider_policy], :latency)
    end

    test "chat_response_attrs/1 keeps strict routing enabled even for rejected Free probes" do
      scope = scope_fixture()

      widget_settings_fixture(scope,
        workflow_contract: "planned_answer",
        live_llm_routes: ["openrouter/nvidia/nemotron-nano-9b-v2:free"]
      )

      assert {:ok, attrs} = Widget.chat_response_attrs(scope)
      assert attrs[:model] == "nvidia/nemotron-nano-9b-v2:free"
      assert attrs[:llm_opts][:provider_policy][:require_parameters] == true
    end

    test "chat_response_attrs/1 routes Cerebras live model through the Cerebras provider" do
      scope = scope_fixture()

      widget_settings_fixture(scope,
        workflow_contract: "planned_answer",
        live_llm_routes: ["cerebras/gpt-oss-120b"],
        live_llm_daily_attempt_limit: 10
      )

      assert {:ok, attrs} = Widget.chat_response_attrs(scope)
      assert attrs[:model] == "gpt-oss-120b"
      assert attrs[:llm_opts][:provider] == :cerebras
      assert attrs[:llm_opts][:model] == "gpt-oss-120b"
      assert attrs[:llm_opts][:cerebras_route_id] == "cerebras/gpt-oss-120b"
      assert attrs[:llm_opts][:live_qa] == true
      assert attrs[:llm_opts][:max_attempts] == 1
      assert attrs[:llm_opts][:workflow_contract] == "planned_answer"
    end

    test "chat_response_attrs/1 normalizes legacy planned tool workflow at validation" do
      scope = scope_fixture()

      {:ok, settings} = Widget.get_or_create_settings(scope)

      assert {:error, changeset} =
               Widget.update_settings(scope, settings, %{
                 llm_mode: "live_openrouter",
                 workflow_contract: "planned_tool_answer",
                 live_llm_routes: ["openrouter/openai/gpt-oss-120b:free"]
               })

      assert "is invalid" in errors_on(changeset).workflow_contract
    end
  end
end
