defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgenticAssistantsAndKnowledgeScopes do
  use Ecto.Migration

  def change do
    create table(:agentic_assistants) do
      add :public_id, :string, null: false
      add :scope_type, :string, null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all)
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :role, :string, null: false
      add :name, :string, null: false
      add :status, :string, null: false, default: "active"
      add :default_knowledge_scope_id, :bigint
      add :settings, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agentic_assistants, [:public_id])
    create index(:agentic_assistants, [:scope_type, :status])
    create index(:agentic_assistants, [:tenant_id])
    create index(:agentic_assistants, [:organization_id])

    create unique_index(:agentic_assistants, [:tenant_id, :role],
             where: "scope_type = 'tenant'",
             name: :agentic_assistants_unique_tenant_role_index
           )

    create unique_index(:agentic_assistants, [:organization_id, :role],
             where: "scope_type = 'organization'",
             name: :agentic_assistants_unique_organization_role_index
           )

    create constraint(:agentic_assistants, :agentic_assistants_scope_type_check,
             check: "scope_type IN ('tenant', 'organization')"
           )

    create constraint(:agentic_assistants, :agentic_assistants_role_check,
             check: "role IN ('tenant_ecommerce', 'organization_catalog')"
           )

    create constraint(:agentic_assistants, :agentic_assistants_status_check,
             check: "status IN ('active', 'disabled')"
           )

    create constraint(:agentic_assistants, :agentic_assistants_scope_owner_check,
             check: """
             (
               scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               scope_type = 'organization'
               AND organization_id IS NOT NULL
               AND tenant_id IS NULL
             )
             """
           )

    create constraint(:agentic_assistants, :agentic_assistants_scope_role_check,
             check: """
             (
               scope_type = 'tenant'
               AND role = 'tenant_ecommerce'
             )
             OR
             (
               scope_type = 'organization'
               AND role = 'organization_catalog'
             )
             """
           )

    create table(:assistant_expertise_profiles) do
      add :assistant_id, references(:agentic_assistants, on_delete: :delete_all), null: false
      add :enabled, :boolean, null: false, default: false
      add :store_domain, :string
      add :customer_segments, {:array, :string}, null: false, default: []
      add :jobs_to_be_done, {:array, :string}, null: false, default: []
      add :language_guidance, {:array, :string}, null: false, default: []
      add :selection_dimensions, {:array, :string}, null: false, default: []
      add :disambiguation_policy, {:array, :string}, null: false, default: []
      add :niche_boundaries, {:array, :string}, null: false, default: []
      add :operator_notes, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:assistant_expertise_profiles, [:assistant_id])

    create table(:knowledge_scopes) do
      add :public_id, :string, null: false
      add :assistant_id, references(:agentic_assistants, on_delete: :delete_all), null: false
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :name, :string, null: false
      add :status, :string, null: false, default: "active"
      add :visibility, :string, null: false, default: "private"
      add :settings, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:knowledge_scopes, [:public_id])
    create unique_index(:knowledge_scopes, [:assistant_id, :name])
    create index(:knowledge_scopes, [:assistant_id, :status])
    create index(:knowledge_scopes, [:organization_id])

    create constraint(:knowledge_scopes, :knowledge_scopes_status_check,
             check: "status IN ('active', 'disabled')"
           )

    create constraint(:knowledge_scopes, :knowledge_scopes_visibility_check,
             check: "visibility IN ('private')"
           )

    alter table(:agentic_assistants) do
      modify :default_knowledge_scope_id,
             references(:knowledge_scopes, on_delete: :nilify_all)
    end

    create index(:agentic_assistants, [:default_knowledge_scope_id])

    create table(:knowledge_scope_tenants) do
      add :knowledge_scope_id, references(:knowledge_scopes, on_delete: :delete_all), null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :status, :string, null: false, default: "active"
      add :priority, :integer, null: false, default: 0
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create index(:knowledge_scope_tenants, [:knowledge_scope_id])
    create index(:knowledge_scope_tenants, [:tenant_id])
    create index(:knowledge_scope_tenants, [:knowledge_scope_id, :status])
    create unique_index(:knowledge_scope_tenants, [:knowledge_scope_id, :tenant_id])

    create constraint(:knowledge_scope_tenants, :knowledge_scope_tenants_status_check,
             check: "status IN ('active', 'disabled')"
           )

    create constraint(:knowledge_scope_tenants, :knowledge_scope_tenants_priority_check,
             check: "priority >= 0"
           )
  end
end
