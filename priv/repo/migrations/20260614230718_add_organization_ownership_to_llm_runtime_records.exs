defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddOrganizationOwnershipToLlmRuntimeRecords do
  use Ecto.Migration

  def change do
    alter table(:llm_attempts) do
      modify :tenant_id, :bigint, null: true
      add :scope_type, :string, null: false, default: "tenant"
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :nilify_all)
    end

    create index(:llm_attempts, [:scope_type, :assistant_id])
    create index(:llm_attempts, [:organization_id, :chat_session_id])
    create index(:llm_attempts, [:organization_id, :status])

    create constraint(:llm_attempts, :llm_attempts_scope_type_check,
             check: "scope_type IN ('tenant', 'organization')"
           )

    create constraint(:llm_attempts, :llm_attempts_owner_check,
             check: """
             (
               scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               scope_type = 'organization'
               AND tenant_id IS NULL
               AND organization_id IS NOT NULL
               AND assistant_id IS NOT NULL
             )
             """
           )

    alter table(:chat_turn_workflow_steps) do
      modify :tenant_id, :bigint, null: true
      add :scope_type, :string, null: false, default: "tenant"
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :nilify_all)
    end

    create index(:chat_turn_workflow_steps, [:scope_type, :assistant_id])
    create index(:chat_turn_workflow_steps, [:organization_id, :chat_turn_id])
    create index(:chat_turn_workflow_steps, [:organization_id, :stage])

    create constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_scope_type_check,
             check: "scope_type IN ('tenant', 'organization')"
           )

    create constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_owner_check,
             check: """
             (
               scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               scope_type = 'organization'
               AND tenant_id IS NULL
               AND organization_id IS NOT NULL
               AND assistant_id IS NOT NULL
             )
             """
           )

    alter table(:chat_turn_workflow_state_snapshots) do
      modify :tenant_id, :bigint, null: true
      add :scope_type, :string, null: false, default: "tenant"
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :nilify_all)
    end

    create index(:chat_turn_workflow_state_snapshots, [:scope_type, :assistant_id],
             name: :chat_turn_workflow_state_snapshots_scope_assistant_index
           )

    create index(:chat_turn_workflow_state_snapshots, [:organization_id, :chat_turn_id],
             name: :chat_turn_workflow_state_snapshots_organization_turn_index
           )

    create index(:chat_turn_workflow_state_snapshots, [:organization_id, :llm_attempt_id],
             name: :chat_turn_workflow_state_snapshots_organization_attempt_index
           )

    create constraint(
             :chat_turn_workflow_state_snapshots,
             :chat_turn_workflow_state_snapshots_scope_type_check,
             check: "scope_type IN ('tenant', 'organization')"
           )

    create constraint(
             :chat_turn_workflow_state_snapshots,
             :chat_turn_workflow_state_snapshots_owner_check,
             check: """
             (
               scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               scope_type = 'organization'
               AND tenant_id IS NULL
               AND organization_id IS NOT NULL
               AND assistant_id IS NOT NULL
             )
             """
           )
  end
end
