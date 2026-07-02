defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgenticWorkflowActivationKillSwitches do
  use Ecto.Migration

  def change do
    create table(:agentic_workflow_activation_kill_switches) do
      add :public_id, :string, null: false
      add :owner_scope_type, :string, null: false

      add :tenant_id,
          references(:tenants, on_delete: :delete_all, name: :aw_kill_switches_tenant_id_fkey)

      add :organization_id,
          references(:organizations, on_delete: :delete_all, name: :aw_kill_switches_org_id_fkey)

      add :assistant_id,
          references(:agentic_assistants,
            on_delete: :delete_all,
            name: :aw_kill_switches_assistant_id_fkey
          ),
          null: false

      add :assistant_surface, :string, null: false
      add :environment, :string, null: false, default: "development"
      add :rollout_scope, :string, null: false, default: "default"
      add :status, :string, null: false, default: "active"
      add :reason_code, :string, null: false
      add :set_at, :utc_datetime, null: false

      add :set_by_id,
          references(:accounts_users,
            on_delete: :nilify_all,
            name: :aw_kill_switches_set_by_id_fkey
          )

      add :cleared_at, :utc_datetime

      add :cleared_by_id,
          references(:accounts_users,
            on_delete: :nilify_all,
            name: :aw_kill_switches_cleared_by_id_fkey
          )

      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agentic_workflow_activation_kill_switches, [:public_id],
             name: :aw_kill_switches_public_id_index
           )

    create index(:agentic_workflow_activation_kill_switches, [:tenant_id],
             name: :aw_kill_switches_tenant_id_index
           )

    create index(:agentic_workflow_activation_kill_switches, [:organization_id],
             name: :aw_kill_switches_org_id_index
           )

    create index(:agentic_workflow_activation_kill_switches, [:assistant_id],
             name: :aw_kill_switches_assistant_id_index
           )

    create index(:agentic_workflow_activation_kill_switches, [:set_by_id],
             name: :aw_kill_switches_set_by_id_index
           )

    create index(:agentic_workflow_activation_kill_switches, [:cleared_by_id],
             name: :aw_kill_switches_cleared_by_id_index
           )

    create unique_index(
             :agentic_workflow_activation_kill_switches,
             [:tenant_id, :assistant_id, :assistant_surface, :environment, :rollout_scope],
             name: :aw_kill_switches_active_tenant_index,
             where: "status = 'active' AND tenant_id IS NOT NULL"
           )

    create unique_index(
             :agentic_workflow_activation_kill_switches,
             [:organization_id, :assistant_id, :assistant_surface, :environment, :rollout_scope],
             name: :aw_kill_switches_active_org_index,
             where: "status = 'active' AND organization_id IS NOT NULL"
           )

    create constraint(
             :agentic_workflow_activation_kill_switches,
             :aw_kill_switches_owner_scope_type_check,
             check: "owner_scope_type IN ('tenant', 'organization')"
           )

    create constraint(
             :agentic_workflow_activation_kill_switches,
             :aw_kill_switches_owner_scope_check,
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

    create constraint(
             :agentic_workflow_activation_kill_switches,
             :aw_kill_switches_surface_check,
             check:
               "assistant_surface IN ('storefront', 'organization_catalog', 'tenant_admin', 'organization_admin', 'reporting')"
           )

    create constraint(
             :agentic_workflow_activation_kill_switches,
             :aw_kill_switches_environment_check,
             check: "environment IN ('development', 'staging', 'production')"
           )

    create constraint(:agentic_workflow_activation_kill_switches, :aw_kill_switches_status_check,
             check: "status IN ('active', 'cleared')"
           )
  end
end
