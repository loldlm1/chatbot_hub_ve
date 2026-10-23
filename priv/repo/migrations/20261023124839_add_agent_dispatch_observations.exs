defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddAgentDispatchObservations do
  use Ecto.Migration

  def change do
    alter table(:agent_provider_dispatches) do
      add :sent_at, :utc_datetime_usec
      add :finished_at, :utc_datetime_usec
      add :input_tokens, :bigint
      add :output_tokens, :bigint
      add :usage_source, :string, null: false, default: "missing"
      add :latency_ms, :bigint
    end

    create constraint(:agent_provider_dispatches, :agent_dispatch_usage_bounds,
             check:
               "(input_tokens IS NULL OR input_tokens >= 0) AND (output_tokens IS NULL OR output_tokens >= 0) AND (latency_ms IS NULL OR latency_ms >= 0) AND usage_source IN ('missing', 'provider_reported')"
           )

    create index(:agent_provider_dispatches, [:sent_at, :run_id], where: "attempt IS NOT NULL")
  end
end
