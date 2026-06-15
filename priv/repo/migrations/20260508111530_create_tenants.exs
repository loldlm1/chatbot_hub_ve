defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateTenants do
  use Ecto.Migration

  def change do
    create table(:tenants) do
      add :name, :string, null: false
      add :public_id, :string, null: false
      add :status, :string, null: false, default: "active"
      add :tier, :string, null: false, default: "starter"
      add :settings, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:tenants, [:public_id])
    create index(:tenants, [:status])
    create index(:tenants, [:tier])

    create constraint(:tenants, :tenants_status_check,
             check: "status IN ('active', 'disabled', 'suspended')"
           )

    create constraint(:tenants, :tenants_tier_check,
             check: "tier IN ('starter', 'growth', 'enterprise')"
           )
  end
end
