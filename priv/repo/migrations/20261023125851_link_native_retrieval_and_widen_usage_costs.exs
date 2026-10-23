defmodule AgenticAssistantPlatformVe.Repo.Migrations.LinkNativeRetrievalAndWidenUsageCosts do
  use Ecto.Migration

  def change do
    alter table(:rag_retrieval_traces) do
      add :agent_run_id, references(:agent_runs, type: :uuid, on_delete: :nilify_all)
      add :turn_generation, :integer
    end

    create index(:rag_retrieval_traces, [:agent_run_id])

    create constraint(:rag_retrieval_traces, :native_retrieval_generation,
             check: "turn_generation IS NULL OR turn_generation >= 0"
           )

    # Match content-free financial integer micros. A narrowing rollback refuses
    # overflow rather than corrupting an observed charge; use the matched owned DB.
    alter table(:usage_events) do
      modify :provider_actual_cost_micros, :bigint, from: {:integer, null: false, default: 0}
    end

    alter table(:usage_daily_rollups) do
      modify :provider_actual_cost_micros, :bigint, from: {:integer, null: false, default: 0}
    end
  end
end
