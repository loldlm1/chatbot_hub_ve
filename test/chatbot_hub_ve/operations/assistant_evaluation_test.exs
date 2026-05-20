defmodule ChatbotHubVe.Operations.AssistantEvaluationTest do
  use ChatbotHubVe.DataCase, async: true

  import Ecto.Query

  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Operations.AssistantEvaluation
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants

  test "default matrix compares multi-turn prompts with a bounded worst-case ceiling" do
    matrix = AssistantEvaluation.matrix()

    assert length(matrix) == 6
    assert AssistantEvaluation.max_provider_requests(matrix) == 18
    assert Enum.all?(matrix, &(&1.prompt_count == 2))

    assert Enum.uniq(Enum.map(matrix, & &1.prompt_family)) == [
             "discovery",
             "comparison",
             "fallback"
           ]

    assert Enum.uniq(Enum.map(matrix, & &1.behavior_mode)) == [
             "generic_baseline",
             "niche_planned_server_tools"
           ]
  end

  test "dry_run returns only safe evaluation planning metadata" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.dry_run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 50
             )

    assert summary.dry_run
    assert summary.planned_cases == 6
    assert summary.max_provider_requests == 18
    assert summary.remaining_daily_attempts_after_max == 32
    assert summary.prompt_budget_modes == ["8k"]
    assert summary.token_budget == 420_000
    assert summary.rpm_limit == 5
    assert summary.runner == "widget_turn"
    refute Map.has_key?(summary, :prompts)
  end

  test "dry_run ignores legacy direct runner options" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.dry_run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 50,
               runner: :direct
             )

    assert summary.runner == "widget_turn"
  end

  test "run uses the widget-turn path by default" do
    scope = scope_fixture()

    prompt_family = %{
      id: "widget_path_smoke",
      prompt: "Hola",
      turns: ["Hola"]
    }

    behavior_mode = %{
      id: "widget_direct",
      workflow_contract: "direct_answer",
      assistant_profile: :none
    }

    assert {:ok, [result]} =
             AssistantEvaluation.run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 10,
               prompt_families: [prompt_family],
               behavior_modes: [behavior_mode],
               models: ["cerebras/gpt-oss-120b"]
             )

    assert result.status == "succeeded"
    assert result.provider_requests == 1

    assert 1 ==
             Repo.aggregate(
               from(turn in Turn, where: turn.tenant_id == ^scope.tenant_id),
               :count
             )
  end

  test "compaction_dry_run plans one long linked chat per budget mode" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.compaction_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               daily_attempt_limit: 50,
               prompt_budget_modes: ["8k", "16k"]
             )

    assert summary.dry_run
    assert summary.evaluation_kind == "single_session_compaction"
    assert summary.planned_cases == 2
    assert summary.planned_chat_sessions == 2
    assert summary.max_provider_requests == 8
    assert summary.remaining_daily_attempts_after_max == 42
    assert summary.prompt_budget_modes == ["8k", "16k"]

    assert [%{prompt_budget_mode: "8k"} = eight_k, %{prompt_budget_mode: "16k"} = sixteen_k] =
             summary.cases

    assert eight_k.planned_chat_sessions == 1
    assert eight_k.seed_message_count > 4
    assert eight_k.seed_token_estimate >= eight_k.session_compaction_min_tokens
    assert eight_k.max_provider_requests == 4

    assert sixteen_k.planned_chat_sessions == 1
    assert sixteen_k.seed_message_count > eight_k.seed_message_count
    assert sixteen_k.seed_token_estimate >= sixteen_k.session_compaction_min_tokens

    refute inspect(summary) =~ "Sigo con el mismo caso"
    refute inspect(summary) =~ "Contexto largo"
  end

  test "context_smoke_dry_run plans one cheap linked chat with bounded recall enabled" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.context_smoke_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               daily_attempt_limit: 50
             )

    assert summary.dry_run
    assert summary.evaluation_kind == "single_session_context_smoke"
    assert summary.planned_cases == 1
    assert summary.planned_chat_sessions == 1
    assert summary.max_provider_requests == 6
    assert summary.remaining_daily_attempts_after_max == 44
    assert summary.prompt_budget_modes == ["8k"]

    assert [%{prompt_budget_mode: "8k"} = smoke] = summary.cases
    assert smoke.planned_chat_sessions == 1
    assert smoke.live_turns == 3
    assert smoke.seed_message_count > 2
    assert smoke.seed_token_estimate >= smoke.session_compaction_min_tokens
    assert smoke.context_recall[:enabled]

    refute inspect(summary) =~ "Volviendo a la poceta"
    refute inspect(summary) =~ "Estoy arreglando mi casa"
  end

  test "tool_smoke_dry_run plans one linked chat that stresses deterministic tools" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.tool_smoke_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               daily_attempt_limit: 50
             )

    assert summary.dry_run
    assert summary.evaluation_kind == "single_session_tool_smoke"
    assert summary.planned_cases == 1
    assert summary.planned_chat_sessions == 1
    assert summary.max_provider_requests == 12
    assert summary.remaining_daily_attempts_after_max == 38
    assert summary.prompt_budget_modes == ["8k"]

    assert [%{prompt_budget_mode: "8k"} = smoke] = summary.cases
    assert smoke.planned_chat_sessions == 1
    assert smoke.live_turns == 6
    assert smoke.seed_message_count == 0
    assert smoke.seed_token_estimate == 0
    refute smoke.context_recall[:enabled]

    refute inspect(summary) =~ "poceta esta negra"
    refute inspect(summary) =~ "filtracion del techo"
  end

  test "dry_run refuses to exceed the configured live QA attempt budget" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:error,
            {:daily_attempt_budget_not_ready,
             %{
               current_daily_openrouter_attempts: 0,
               required_provider_requests: 18,
               daily_attempt_limit: 15
             }}} =
             AssistantEvaluation.dry_run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 15
             )
  end

  test "rubric flags keep the compact review shape and detect markdown-like output" do
    assert AssistantEvaluation.rubric_dimensions() == [
             "grounding",
             "niche_fit",
             "clarification_quality",
             "unsupported_claim_avoidance",
             "read_only_compliance",
             "plain_text_compliance",
             "helpful_fallback"
           ]

    assert AssistantEvaluation.rubric_flags("fallback", "**Hola**")[
             "plain_text_compliance"
           ] == "fail"

    assert AssistantEvaluation.rubric_flags("fallback", "Hola")["helpful_fallback"] ==
             "manual_review"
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
