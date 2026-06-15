defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateCatalogSyncRuns do
  use Ecto.Migration

  def change do
    create table(:catalog_sync_runs) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :ecommerce_connection_setting_id,
          references(:ecommerce_connection_settings, on_delete: :delete_all),
          null: false

      add :status, :string, null: false, default: "running"
      add :sync_mode, :string, null: false, default: "full"
      add :started_at, :utc_datetime, null: false
      add :finished_at, :utc_datetime
      add :last_cursor, :string
      add :products_seen, :integer, null: false, default: 0
      add :products_inserted, :integer, null: false, default: 0
      add :products_updated, :integer, null: false, default: 0
      add :products_soft_deleted, :integer, null: false, default: 0
      add :error_type, :string
      add :error_message, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create index(:catalog_sync_runs, [:tenant_id, :ecommerce_connection_setting_id, :status],
             name: :catalog_sync_runs_tenant_connection_status_index
           )

    create index(:catalog_sync_runs, [:tenant_id, :inserted_at])
    create index(:catalog_sync_runs, [:ecommerce_connection_setting_id])

    create constraint(:catalog_sync_runs, :catalog_sync_runs_status_check,
             check: "status IN ('running', 'succeeded', 'failed')"
           )

    create constraint(:catalog_sync_runs, :catalog_sync_runs_sync_mode_check,
             check: "sync_mode IN ('full')"
           )
  end
end
