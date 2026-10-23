defmodule AgenticAssistantPlatformVe.Repo.Migrations.PreserveAgentToolChargesAndEvidenceSnapshots do
  use Ecto.Migration

  def change do
    create table(:agent_tool_charges) do
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :task_digest, :binary, null: false
      add :ordinal, :integer, null: false
      add :call_digest, :binary, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:agent_tool_charges, [:run_id, :task_digest, :ordinal])
    drop unique_index(:agent_catalog_evidence, [:run_id, :product_id])
    create index(:agent_catalog_evidence, [:run_id, :product_id])
  end
end
