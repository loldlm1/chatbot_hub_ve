defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgenticWorkflowPersistence do
  use Ecto.Migration

  def change do
    create table(:agentic_workflows) do
      add :public_id, :string, null: false
      add :key, :string, null: false
      add :name, :string, null: false
      add :description, :text
      add :owner_scope_type, :string, null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all)
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :status, :string, null: false, default: "active"
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agentic_workflows, [:public_id])
    create index(:agentic_workflows, [:tenant_id])
    create index(:agentic_workflows, [:organization_id])
    create index(:agentic_workflows, [:owner_scope_type, :status])

    create unique_index(:agentic_workflows, [:tenant_id, :key],
             where: "owner_scope_type = 'tenant'",
             name: :agentic_workflows_unique_tenant_key_index
           )

    create unique_index(:agentic_workflows, [:organization_id, :key],
             where: "owner_scope_type = 'organization'",
             name: :agentic_workflows_unique_organization_key_index
           )

    create constraint(:agentic_workflows, :agentic_workflows_owner_scope_type_check,
             check: "owner_scope_type IN ('tenant', 'organization')"
           )

    create constraint(:agentic_workflows, :agentic_workflows_status_check,
             check: "status IN ('active', 'disabled', 'archived')"
           )

    create constraint(:agentic_workflows, :agentic_workflows_owner_scope_check,
             check: """
             (
               owner_scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               owner_scope_type = 'organization'
               AND organization_id IS NOT NULL
               AND tenant_id IS NULL
             )
             """
           )

    create table(:agentic_workflow_versions) do
      add :public_id, :string, null: false

      add :agentic_workflow_id, references(:agentic_workflows, on_delete: :delete_all),
        null: false

      add :version_number, :integer, null: false
      add :version_label, :string
      add :validation_status, :string, null: false, default: "pending"
      add :mermaid_source, :text, null: false
      add :sidecar_json, :map, null: false, default: fragment("'{}'::jsonb")
      add :compiled_workflow_json, :map, null: false, default: fragment("'{}'::jsonb")
      add :validation_report_json, :map, null: false, default: fragment("'{}'::jsonb")
      add :source_manifest, :map, null: false, default: fragment("'{}'::jsonb")
      add :graph_hash, :string, null: false
      add :sidecar_hash, :string, null: false
      add :compiled_hash, :string, null: false
      add :hash_status, :string, null: false, default: "placeholder"
      add :schema_refs, :map, null: false, default: fragment("'{}'::jsonb")
      add :prompt_refs, :map, null: false, default: fragment("'{}'::jsonb")
      add :tool_grant_refs, :map, null: false, default: fragment("'{}'::jsonb")
      add :model_route_policy, :map, null: false, default: fragment("'{}'::jsonb")
      add :context_memory_policy, :map, null: false, default: fragment("'{}'::jsonb")
      add :retry_timeout_budget_policy, :map, null: false, default: fragment("'{}'::jsonb")
      add :approval_policy, :map, null: false, default: fragment("'{}'::jsonb")
      add :compiler_name, :string, null: false
      add :compiler_version, :string, null: false
      add :compiler_contract_version, :string, null: false
      add :created_by_id, references(:accounts_users, on_delete: :nilify_all)
      add :reviewed_by_id, references(:accounts_users, on_delete: :nilify_all)
      add :reviewed_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agentic_workflow_versions, [:public_id])

    create unique_index(:agentic_workflow_versions, [:agentic_workflow_id, :version_number],
             name: :agentic_workflow_versions_workflow_version_number_index
           )

    create index(:agentic_workflow_versions, [:agentic_workflow_id, :validation_status],
             name: :agentic_workflow_versions_workflow_status_index
           )

    create index(:agentic_workflow_versions, [:created_by_id])
    create index(:agentic_workflow_versions, [:reviewed_by_id])

    create constraint(:agentic_workflow_versions, :agentic_workflow_versions_number_check,
             check: "version_number > 0"
           )

    create constraint(:agentic_workflow_versions, :agentic_workflow_versions_status_check,
             check: "validation_status IN ('pending', 'valid', 'invalid')"
           )

    create constraint(:agentic_workflow_versions, :agentic_workflow_versions_hash_status_check,
             check: "hash_status IN ('placeholder', 'computed')"
           )

    create table(:agentic_workflow_assignments) do
      add :public_id, :string, null: false
      add :owner_scope_type, :string, null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all)
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :delete_all), null: false

      add :agentic_workflow_id, references(:agentic_workflows, on_delete: :delete_all),
        null: false

      add :agentic_workflow_version_id,
          references(:agentic_workflow_versions, on_delete: :delete_all),
          null: false

      add :assistant_surface, :string, null: false
      add :environment, :string, null: false, default: "development"
      add :rollout_scope, :string, null: false, default: "default"
      add :status, :string, null: false, default: "active"
      add :activation_reason, :string, null: false, default: "manual"
      add :activated_by_id, references(:accounts_users, on_delete: :nilify_all)
      add :activated_at, :utc_datetime, null: false
      add :deactivated_at, :utc_datetime

      add :replaced_by_assignment_id,
          references(:agentic_workflow_assignments, on_delete: :nilify_all)

      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agentic_workflow_assignments, [:public_id])
    create index(:agentic_workflow_assignments, [:tenant_id])
    create index(:agentic_workflow_assignments, [:organization_id])
    create index(:agentic_workflow_assignments, [:assistant_id])
    create index(:agentic_workflow_assignments, [:agentic_workflow_id])
    create index(:agentic_workflow_assignments, [:agentic_workflow_version_id])
    create index(:agentic_workflow_assignments, [:activated_by_id])
    create index(:agentic_workflow_assignments, [:replaced_by_assignment_id])

    create index(
             :agentic_workflow_assignments,
             [
               :owner_scope_type,
               :assistant_id,
               :assistant_surface,
               :environment,
               :rollout_scope
             ],
             name: :agentic_workflow_assignments_resolution_index
           )

    create unique_index(
             :agentic_workflow_assignments,
             [:tenant_id, :assistant_id, :assistant_surface, :environment, :rollout_scope],
             where: "owner_scope_type = 'tenant' AND status = 'active'",
             name: :agentic_workflow_assignments_active_tenant_index
           )

    create unique_index(
             :agentic_workflow_assignments,
             [:organization_id, :assistant_id, :assistant_surface, :environment, :rollout_scope],
             where: "owner_scope_type = 'organization' AND status = 'active'",
             name: :agentic_workflow_assignments_active_organization_index
           )

    create constraint(
             :agentic_workflow_assignments,
             :agentic_workflow_assignments_owner_scope_type_check,
             check: "owner_scope_type IN ('tenant', 'organization')"
           )

    create constraint(
             :agentic_workflow_assignments,
             :agentic_workflow_assignments_owner_scope_check,
             check: """
             (
               owner_scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               owner_scope_type = 'organization'
               AND organization_id IS NOT NULL
               AND tenant_id IS NULL
             )
             """
           )

    create constraint(:agentic_workflow_assignments, :agentic_workflow_assignments_surface_check,
             check:
               "assistant_surface IN ('storefront', 'organization_catalog', 'tenant_admin', 'organization_admin', 'reporting')"
           )

    create constraint(
             :agentic_workflow_assignments,
             :agentic_workflow_assignments_environment_check,
             check: "environment IN ('development', 'staging', 'production')"
           )

    create constraint(:agentic_workflow_assignments, :agentic_workflow_assignments_status_check,
             check: "status IN ('active', 'replaced', 'disabled')"
           )

    create constraint(
             :agentic_workflow_assignments,
             :agentic_workflow_assignments_activation_reason_check,
             check: "activation_reason IN ('initial', 'upgrade', 'rollback', 'manual')"
           )
  end
end
