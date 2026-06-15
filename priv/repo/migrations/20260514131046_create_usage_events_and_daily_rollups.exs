defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateUsageEventsAndDailyRollups do
  use Ecto.Migration

  def change do
    create table(:usage_events) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :event_type, :string, null: false
      add :source, :string, null: false
      add :status, :string, null: false, default: "succeeded"
      add :occurred_at, :utc_datetime, null: false
      add :idempotency_key, :string
      add :reference_type, :string
      add :reference_id, :bigint
      add :reference_public_id, :string
      add :provider, :string, null: false, default: "none"
      add :model, :string, null: false, default: "none"
      add :error_type, :string
      add :message_count, :integer, null: false, default: 0
      add :llm_attempt_count, :integer, null: false, default: 0
      add :retrieval_count, :integer, null: false, default: 0
      add :integration_event_count, :integer, null: false, default: 0
      add :input_tokens, :integer, null: false, default: 0
      add :output_tokens, :integer, null: false, default: 0
      add :estimated_cost_micros, :integer, null: false, default: 0
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create index(:usage_events, [:tenant_id, :occurred_at])
    create index(:usage_events, [:tenant_id, :event_type])
    create index(:usage_events, [:tenant_id, :source])
    create index(:usage_events, [:tenant_id, :provider, :model])
    create index(:usage_events, [:reference_type, :reference_id])

    create unique_index(:usage_events, [:tenant_id, :idempotency_key],
             where: "idempotency_key IS NOT NULL",
             name: :usage_events_tenant_idempotency_key_index
           )

    create constraint(:usage_events, :usage_events_status_check,
             check: "status IN ('succeeded', 'failed', 'rate_limited', 'blocked', 'skipped')"
           )

    create constraint(:usage_events, :usage_events_counts_nonnegative_check,
             check:
               "message_count >= 0 AND llm_attempt_count >= 0 AND retrieval_count >= 0 AND integration_event_count >= 0 AND input_tokens >= 0 AND output_tokens >= 0 AND estimated_cost_micros >= 0"
           )

    create table(:usage_daily_rollups) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :date, :date, null: false
      add :event_type, :string, null: false, default: "all"
      add :source, :string, null: false, default: "all"
      add :status, :string, null: false, default: "all"
      add :provider, :string, null: false, default: "all"
      add :model, :string, null: false, default: "all"
      add :event_count, :integer, null: false, default: 0
      add :message_count, :integer, null: false, default: 0
      add :llm_attempt_count, :integer, null: false, default: 0
      add :retrieval_count, :integer, null: false, default: 0
      add :integration_event_count, :integer, null: false, default: 0
      add :input_tokens, :integer, null: false, default: 0
      add :output_tokens, :integer, null: false, default: 0
      add :estimated_cost_micros, :integer, null: false, default: 0
      add :error_count, :integer, null: false, default: 0
      add :rate_limited_count, :integer, null: false, default: 0
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :usage_daily_rollups,
             [:tenant_id, :date, :event_type, :source, :status, :provider, :model],
             name: :usage_daily_rollups_unique_dimension_index
           )

    create index(:usage_daily_rollups, [:tenant_id, :date])

    create constraint(:usage_daily_rollups, :usage_daily_rollups_counts_nonnegative_check,
             check:
               "event_count >= 0 AND message_count >= 0 AND llm_attempt_count >= 0 AND retrieval_count >= 0 AND integration_event_count >= 0 AND input_tokens >= 0 AND output_tokens >= 0 AND estimated_cost_micros >= 0 AND error_count >= 0 AND rate_limited_count >= 0"
           )
  end
end
