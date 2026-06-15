defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateOrganizationsAndMemberships do
  use Ecto.Migration

  def change do
    create table(:organizations) do
      add :name, :string, null: false
      add :public_id, :string, null: false
      add :status, :string, null: false, default: "active"
      add :kind, :string, null: false, default: "other"
      add :settings, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:organizations, [:public_id])
    create index(:organizations, [:status])
    create index(:organizations, [:kind])

    create constraint(:organizations, :organizations_status_check,
             check: "status IN ('active', 'disabled', 'suspended')"
           )

    create constraint(:organizations, :organizations_kind_check,
             check: "kind IN ('mall', 'franchise', 'network', 'other')"
           )

    create table(:organization_tenants) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :relationship_type, :string, null: false, default: "member"
      add :status, :string, null: false, default: "active"
      add :display_order, :integer, null: false, default: 0
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create index(:organization_tenants, [:organization_id])
    create index(:organization_tenants, [:tenant_id])
    create index(:organization_tenants, [:organization_id, :status])
    create unique_index(:organization_tenants, [:organization_id, :tenant_id])

    create constraint(:organization_tenants, :organization_tenants_relationship_type_check,
             check: "relationship_type IN ('member', 'franchise', 'anchor', 'managed')"
           )

    create constraint(:organization_tenants, :organization_tenants_status_check,
             check: "status IN ('active', 'disabled')"
           )

    create constraint(:organization_tenants, :organization_tenants_display_order_check,
             check: "display_order >= 0"
           )

    create table(:organization_origins) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :origin, :string, null: false
      add :status, :string, null: false, default: "active"

      timestamps(type: :utc_datetime)
    end

    create index(:organization_origins, [:organization_id])
    create unique_index(:organization_origins, [:organization_id, :origin])

    create constraint(:organization_origins, :organization_origins_status_check,
             check: "status IN ('active', 'disabled')"
           )
  end
end
