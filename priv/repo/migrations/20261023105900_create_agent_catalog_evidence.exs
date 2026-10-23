defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgentCatalogEvidence do
  use Ecto.Migration

  def change do
    create table(:agent_catalog_evidence, primary_key: false) do
      add :reference, :uuid, primary_key: true
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :source_tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :product_id, :bigint, null: false
      add :citation, :map, null: false
      add :expires_at, :utc_datetime_usec, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:agent_catalog_evidence, [:run_id, :product_id])
    create index(:agent_catalog_evidence, [:expires_at])
  end
end
