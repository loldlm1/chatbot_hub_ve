defmodule Mix.Tasks.Assistant.EvaluateTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.Tenants

  test "supports a dry-run without spending provider requests" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    output =
      capture_io(fn ->
        Mix.Task.rerun("assistant.evaluate", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--origin",
          "https://store.example.com",
          "--daily-attempt-limit",
          "50"
        ])
      end)

    assert output =~ "dry_run=true"
    assert output =~ "planned_cases=3"
    assert output =~ "max_provider_requests=42"
    assert output =~ "prompt_budget_modes=8k"
    assert output =~ "token_budget=420000"
    assert output =~ "pass --execute"
  end

  test "supports a compaction dry-run with one chat per budget" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    output =
      capture_io(fn ->
        Mix.Task.rerun("assistant.evaluate", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--origin",
          "https://store.example.com",
          "--daily-attempt-limit",
          "50",
          "--compaction",
          "--prompt-budget-modes",
          "8k,16k"
        ])
      end)

    assert output =~ "evaluation_kind=single_session_compaction"
    assert output =~ "planned_chat_sessions=2"
    assert output =~ "max_provider_requests=28"
    assert output =~ "compaction_case=long_chat_compaction:8k:openrouter/openai/gpt-oss-120b"
    assert output =~ "budget=16k"
    assert output =~ "seed_messages="
    assert output =~ "pass --execute"
  end

  test "supports a context smoke dry-run with one linked chat" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    output =
      capture_io(fn ->
        Mix.Task.rerun("assistant.evaluate", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--origin",
          "https://store.example.com",
          "--daily-attempt-limit",
          "50",
          "--context-smoke"
        ])
      end)

    assert output =~ "evaluation_kind=single_session_context_smoke"
    assert output =~ "planned_chat_sessions=1"
    assert output =~ "max_provider_requests=21"
    assert output =~ "context_smoke_case=context_smoke:8k:openrouter/openai/gpt-oss-120b"
    assert output =~ "recall_enabled=true"
    assert output =~ "pass --execute"
  end

  test "supports a tool smoke dry-run with one linked chat" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    output =
      capture_io(fn ->
        Mix.Task.rerun("assistant.evaluate", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--origin",
          "https://store.example.com",
          "--daily-attempt-limit",
          "50",
          "--tool-smoke"
        ])
      end)

    assert output =~ "evaluation_kind=single_session_tool_smoke"
    assert output =~ "planned_chat_sessions=1"
    assert output =~ "max_provider_requests=42"
    assert output =~ "tool_smoke_case=tool_smoke:8k:openrouter/openai/gpt-oss-120b"
    assert output =~ "pass --execute"
  end

  test "supports a tenant route-order tool smoke dry-run" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    widget_settings_fixture(scope,
      live_llm_routes: [
        "openrouter/google/gemma-4-26b-a4b-it",
        "openrouter/openai/gpt-oss-120b"
      ],
      llm_response_retry_budget: 1
    )

    output =
      capture_io(fn ->
        Mix.Task.rerun("assistant.evaluate", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--origin",
          "https://store.example.com",
          "--daily-attempt-limit",
          "200",
          "--tool-smoke",
          "--tenant-routes",
          "--tenant-route-limit",
          "2"
        ])
      end)

    assert output =~ "evaluation_kind=single_session_tool_smoke"
    assert output =~ "max_provider_requests=168"
    assert output =~ "route_mode=tenant_live_llm_routes"

    assert output =~
             "route_ids=openrouter/google/gemma-4-26b-a4b-it,openrouter/openai/gpt-oss-120b"

    assert output =~ "tenant_route_limit=2"
    assert output =~ "provider_request_route_multiplier=4"
    assert output =~ "pass --execute"
  end

  test "formats route diagnostics without provider payloads" do
    lines =
      Mix.Tasks.Assistant.Evaluate.route_diagnostic_lines(%{
        case_id: "tool_smoke:8k:openrouter/openai/gpt-oss-120b",
        route_diagnostics: %{
          routes: [
            %{
              route_index: 1,
              route_count: 3,
              route_id: "openrouter/deepseek/deepseek-v4-flash",
              models: ["deepseek/deepseek-v4-flash"],
              attempts: 2,
              succeeded: 1,
              failed: 1,
              timeout_count: 1,
              invalid_response_count: 0,
              fallback_count: 0,
              structured_retry_count: 0,
              input_tokens: 1200,
              output_tokens: 220,
              provider_actual_cost_micros: 7,
              failure_types: ["timeout"],
              fallback_reasons: ["timeout"]
            }
          ]
        }
      })

    assert lines == [
             "route_diag case=tool_smoke:8k:openrouter/openai/gpt-oss-120b route_index=1/3 route=openrouter/deepseek/deepseek-v4-flash attempts=2 succeeded=1 failed=1 timeouts=1 invalid_responses=0 fallbacks=0 structured_retries=0 input_tokens=1200 output_tokens=220 provider_actual_cost_micros=7 failure_types=timeout fallback_reasons=timeout"
           ]

    refute Enum.join(lines, "\n") =~ "Bearer"
    refute Enum.join(lines, "\n") =~ "prompt"
  end

  test "supports a corpus dry-run with safe case plans" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    output =
      capture_io(fn ->
        Mix.Task.rerun("assistant.evaluate", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--origin",
          "https://store.example.com",
          "--daily-attempt-limit",
          "100",
          "--corpus",
          "general_store_baseline_v1",
          "--corpus",
          "hardware_store_niche_probe_v1"
        ])
      end)

    assert output =~ "evaluation_kind=corpus"
    assert output =~ "planned_cases=8"
    assert output =~ "max_provider_requests=77"
    assert output =~ "corpus_tracks=general_store_baseline,hardware_store_niche_probe"
    assert output =~ "staging_baseline tenant=#{scope.tenant_public_id}"
    assert output =~ "corpus_case=general_store_baseline_v1:general-price-comparison"
    assert output =~ "corpus_case=hardware_store_niche_probe_v1:poceta-sarro-query-fitness"
    assert output =~ "price_required=true"
    assert output =~ "pass --execute"
    refute output =~ "Compara las opciones disponibles"
    refute output =~ "manchas oscuras de sarro"
  end

  test "supports long-chat corpus dry-run with workflow comparison and hidden seeds" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    output =
      capture_io(fn ->
        Mix.Task.rerun("assistant.evaluate", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--origin",
          "https://store.example.com",
          "--daily-attempt-limit",
          "50",
          "--corpus",
          "general_store_long_chat_service_v1",
          "--workflow-contracts",
          "direct_answer,planned_tool_answer"
        ])
      end)

    assert output =~ "evaluation_kind=corpus"
    assert output =~ "planned_cases=1"
    assert output =~ "max_provider_requests=15"
    refute output =~ "workflow=direct_answer"
    assert output =~ "workflow=planned_tool_answer"
    assert output =~ "expertise=general_store"
    assert output =~ "force_compaction=true"
    assert output =~ "corpus_seed case=general_store_long_chat_service_v1"
    refute output =~ "Estoy armando una compra grande"
  end

  defp enable_assistant_profile(scope) do
    {:ok, profile} = Tenants.get_or_create_assistant_profile(scope)

    {:ok, _profile} =
      Tenants.update_assistant_profile(scope, profile, %{
        enabled: true,
        store_domain: "Ferreteria",
        selection_dimensions: ["Distinguir uso domestico y profesional"]
      })
  end
end
