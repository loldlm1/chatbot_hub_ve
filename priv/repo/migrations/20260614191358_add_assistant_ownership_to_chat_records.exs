defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddAssistantOwnershipToChatRecords do
  use Ecto.Migration

  def change do
    alter table(:chat_sessions) do
      modify :tenant_id, :bigint, null: true
      add :scope_type, :string, null: false, default: "tenant"
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :nilify_all)
    end

    create index(:chat_sessions, [:scope_type, :assistant_id])
    create index(:chat_sessions, [:organization_id, :status])
    create index(:chat_sessions, [:organization_id, :public_id])

    create constraint(:chat_sessions, :chat_sessions_scope_type_check,
             check: "scope_type IN ('tenant', 'organization')"
           )

    create constraint(:chat_sessions, :chat_sessions_owner_check,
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

    alter table(:chat_messages) do
      modify :tenant_id, :bigint, null: true
      add :scope_type, :string, null: false, default: "tenant"
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :nilify_all)
    end

    create index(:chat_messages, [:scope_type, :assistant_id])
    create index(:chat_messages, [:organization_id, :chat_session_id])

    create constraint(:chat_messages, :chat_messages_scope_type_check,
             check: "scope_type IN ('tenant', 'organization')"
           )

    create constraint(:chat_messages, :chat_messages_owner_check,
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

    alter table(:chat_turns) do
      modify :tenant_id, :bigint, null: true
      add :scope_type, :string, null: false, default: "tenant"
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :nilify_all)
    end

    create index(:chat_turns, [:scope_type, :assistant_id])
    create index(:chat_turns, [:organization_id, :chat_session_id])
    create index(:chat_turns, [:organization_id, :status])

    create unique_index(:chat_turns, [:scope_type, :chat_session_id, :client_turn_id],
             name: :chat_turns_scope_session_client_turn_index
           )

    create constraint(:chat_turns, :chat_turns_scope_type_check,
             check: "scope_type IN ('tenant', 'organization')"
           )

    create constraint(:chat_turns, :chat_turns_owner_check,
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
