defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddProviderUsageAccountingToAttemptsAndUsage do
  use Ecto.Migration

  def change do
    alter table(:llm_attempts) do
      add :provider_actual_cost_micros, :integer
    end

    alter table(:usage_events) do
      add :provider_actual_cost_micros, :integer, null: false, default: 0
    end

    alter table(:usage_daily_rollups) do
      add :provider_actual_cost_micros, :integer, null: false, default: 0
    end

    create constraint(:llm_attempts, :llm_attempts_provider_actual_cost_nonnegative_check,
             check: "provider_actual_cost_micros IS NULL OR provider_actual_cost_micros >= 0"
           )

    create constraint(:usage_events, :usage_events_provider_actual_cost_nonnegative_check,
             check: "provider_actual_cost_micros >= 0"
           )

    create constraint(
             :usage_daily_rollups,
             :usage_daily_rollups_provider_actual_cost_nonnegative_check,
             check: "provider_actual_cost_micros >= 0"
           )
  end
end
