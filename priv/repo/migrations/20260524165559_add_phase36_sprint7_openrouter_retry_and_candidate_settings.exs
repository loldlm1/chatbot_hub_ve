defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddPhase36Sprint7OpenrouterRetryAndCandidateSettings do
  use Ecto.Migration

  def change do
    alter table(:widget_settings) do
      add :llm_response_retry_budget, :integer, null: false, default: 1

      add :openrouter_fallback_provider_strategy, :string,
        null: false,
        default: "capability_throughput_price"
    end

    create constraint(:widget_settings, :widget_settings_llm_response_retry_budget_check,
             check: "llm_response_retry_budget BETWEEN 0 AND 2"
           )

    create constraint(
             :widget_settings,
             :widget_settings_openrouter_fallback_provider_strategy_check,
             check:
               "openrouter_fallback_provider_strategy IN ('capability_only', 'capability_throughput_price')"
           )
  end
end
