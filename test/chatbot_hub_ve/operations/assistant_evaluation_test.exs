defmodule ChatbotHubVe.Operations.AssistantEvaluationTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Operations.AssistantEvaluation
  alias ChatbotHubVe.Tenants

  test "default matrix compares multi-turn prompts with a bounded worst-case ceiling" do
    matrix = AssistantEvaluation.matrix()

    assert length(matrix) == 9
    assert AssistantEvaluation.max_provider_requests(matrix) == 36
    assert Enum.all?(matrix, &(&1.prompt_count == 2))

    assert Enum.uniq(Enum.map(matrix, & &1.prompt_family)) == [
             "discovery",
             "comparison",
             "fallback"
           ]

    assert Enum.uniq(Enum.map(matrix, & &1.behavior_mode)) == [
             "generic_baseline",
             "niche_planned",
             "niche_planned_tool"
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
    assert summary.planned_cases == 9
    assert summary.max_provider_requests == 36
    assert summary.remaining_daily_attempts_after_max == 14
    assert summary.prompt_budget_modes == ["8k"]
    assert summary.token_budget == 420_000
    assert summary.rpm_limit == 5
    refute Map.has_key?(summary, :prompts)
  end

  test "dry_run refuses to exceed the configured live QA attempt budget" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:error,
            {:daily_attempt_budget_not_ready,
             %{
               current_daily_openrouter_attempts: 0,
               required_provider_requests: 36,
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
        niche: "Ferreteria",
        selection_heuristics: ["Distinguir uso domestico y profesional"]
      })
  end
end
