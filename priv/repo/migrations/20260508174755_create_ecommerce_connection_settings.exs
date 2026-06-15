defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateEcommerceConnectionSettings do
  use Ecto.Migration

  def change do
    create table(:ecommerce_connection_settings) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :provider, :string, null: false, default: "custom"
      add :base_url, :string, null: false
      add :status, :string, null: false, default: "active"
      add :auth_strategy, :string, null: false, default: "bearer"
      add :credential_hint, :string
      add :settings, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :last_checked_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:ecommerce_connection_settings, [:tenant_id])
    create index(:ecommerce_connection_settings, [:tenant_id, :status])
    create index(:ecommerce_connection_settings, [:tenant_id, :provider])

    create unique_index(:ecommerce_connection_settings, [:tenant_id, :name],
             name: :ecommerce_connection_settings_active_name_index,
             where: "status = 'active'"
           )

    create constraint(
             :ecommerce_connection_settings,
             :ecommerce_connection_settings_status_check,
             check: "status IN ('active', 'disabled', 'error')"
           )

    create constraint(
             :ecommerce_connection_settings,
             :ecommerce_connection_settings_auth_strategy_check,
             check: "auth_strategy IN ('bearer')"
           )
  end
end
