defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateTenantOrigins do
  use Ecto.Migration

  def change do
    create table(:tenant_origins) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :origin, :string, null: false
      add :status, :string, null: false, default: "active"

      timestamps(type: :utc_datetime)
    end

    create index(:tenant_origins, [:tenant_id])
    create unique_index(:tenant_origins, [:tenant_id, :origin])

    create constraint(:tenant_origins, :tenant_origins_status_check,
             check: "status IN ('active', 'disabled')"
           )
  end
end
