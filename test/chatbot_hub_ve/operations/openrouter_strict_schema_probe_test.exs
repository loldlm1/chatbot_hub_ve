defmodule ChatbotHubVe.Operations.OpenRouterStrictSchemaProbeTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Operations.OpenRouterStrictSchemaProbe

  test "plans a dry-run strict schema route, phase, and healing matrix safely" do
    scope = scope_fixture()

    widget_settings_fixture(scope,
      llm_mode: "live_openrouter",
      workflow_contract: "planned_answer",
      live_llm_routes: [
        "openrouter/openai/gpt-oss-120b",
        "openrouter/google/gemini-3.1-flash-lite"
      ],
      live_llm_daily_attempt_limit: 25
    )

    assert {:ok, report} =
             OpenRouterStrictSchemaProbe.dry_run(
               scope: scope,
               phase: "planner,final_answer",
               healing: "both",
               samples: 1
             )

    assert report.status == "dry_run"
    assert report.tenant_public_id == scope.tenant_public_id

    assert report.routes == [
             "openrouter/openai/gpt-oss-120b",
             "openrouter/google/gemini-3.1-flash-lite"
           ]

    assert report.phases == ["planner", "final_answer"]
    assert report.healing_modes == ["off", "on"]
    assert report.planned_attempts == 8
    assert report.executed_attempts == 0
    assert report.daily_attempt_limit == 25
    assert report.summary.raw_strict_total == 4
    assert report.summary.healed_strict_total == 4
    assert report.summary.estimated_cost_micros > 0

    assert planner_raw =
             Enum.find(report.probes, fn probe ->
               probe.route_id == "openrouter/openai/gpt-oss-120b" and
                 probe.phase == "planner" and probe.healing_mode == "off"
             end)

    assert planner_raw.status == "dry_run"
    assert planner_raw.ordered_route_index == 1
    assert planner_raw.ordered_route_count == 2
    assert planner_raw.request_models == ["openai/gpt-oss-120b"]
    assert planner_raw.schema_name == "assistant_turn_plan"
    assert planner_raw.strict == true
    assert planner_raw.response_format_sent == true
    assert planner_raw.structured_outputs_sent == true
    assert planner_raw.provider_require_parameters == true
    assert planner_raw.plugins_sent == true
    assert planner_raw.plugin_ids == ["response-healing"]
    assert planner_raw.response_healing_requested == false
    assert "plugins" in planner_raw.request_body_keys

    assert final_healed =
             Enum.find(report.probes, fn probe ->
               probe.route_id == "openrouter/google/gemini-3.1-flash-lite" and
                 probe.phase == "final_answer" and probe.healing_mode == "on"
             end)

    assert final_healed.ordered_route_index == 2
    assert final_healed.schema_name == "assistant_answer"
    assert final_healed.response_healing_requested == true
    refute inspect(report) =~ "Responde una ayuda breve"
    refute inspect(report) =~ "Hola"
  end

  test "supports explicit route overrides in dry-run mode" do
    scope = scope_fixture()

    widget_settings_fixture(scope,
      llm_mode: "live_openrouter",
      live_llm_routes: ["openrouter/openai/gpt-oss-120b"],
      live_llm_daily_attempt_limit: 10
    )

    assert {:ok, report} =
             OpenRouterStrictSchemaProbe.dry_run(
               scope: scope,
               routes: "openrouter/deepseek/deepseek-v4-flash",
               phase: "planner",
               healing: "on",
               samples: 2
             )

    assert report.routes == ["openrouter/deepseek/deepseek-v4-flash"]
    assert report.planned_attempts == 2
    assert Enum.all?(report.probes, &(&1.request_models == ["deepseek/deepseek-v4-flash"]))
    assert Enum.all?(report.probes, &(&1.response_healing_requested == true))
  end

  test "blocks execute mode before spending requests when the live guard is exceeded" do
    scope = scope_fixture()

    widget_settings_fixture(scope,
      llm_mode: "live_openrouter",
      live_llm_routes: ["openrouter/openai/gpt-oss-120b"],
      live_llm_daily_attempt_limit: 10
    )

    assert {:error,
            {:live_probe_attempt_limit_exceeded,
             %{required_provider_requests: 4, max_live_attempts: 3}}} =
             OpenRouterStrictSchemaProbe.run(
               scope: scope,
               phase: "planner,final_answer",
               healing: "both",
               samples: 1,
               max_live_attempts: 3
             )
  end

  test "rejects non-OpenRouter routes" do
    scope = scope_fixture()

    widget_settings_fixture(scope,
      llm_mode: "live_openrouter",
      live_llm_routes: ["cerebras/gpt-oss-120b"],
      live_llm_daily_attempt_limit: 10
    )

    assert {:error, {:unsupported_route_provider, "cerebras/gpt-oss-120b"}} =
             OpenRouterStrictSchemaProbe.dry_run(scope: scope)
  end
end
