defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAdminAgentAuthorityAndEffects do
  use Ecto.Migration

  def change do
    create table(:agent_admin_integrations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :tenant_id, references(:tenants, on_delete: :restrict), null: false
      add :binding_id, :uuid, null: false
      add :issuer, :text, null: false
      add :audience, :text, null: false
      add :store_id, :string, null: false
      add :client_id, :string, null: false
      add :key_id, :string, null: false
      add :public_key, :text, null: false
      add :encrypted_token, :binary, null: false
      add :version, :integer, null: false, default: 1
      add :status, :string, null: false, default: "active"
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_admin_integrations, [:issuer, :store_id])
    create unique_index(:agent_admin_integrations, [:id, :tenant_id])
    create index(:agent_admin_integrations, [:tenant_id])

    create table(:agent_admin_sessions, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :tenant_id, references(:tenants, on_delete: :restrict), null: false

      add :integration_id,
          references(:agent_admin_integrations,
            type: :uuid,
            with: [tenant_id: :tenant_id],
            on_delete: :restrict
          ),
          null: false

      add :integration_version, :integer, null: false
      add :actor_id, :string, null: false
      add :store_id, :string, null: false
      add :delegation_id, :uuid, null: false
      add :token_digest, :binary, null: false
      add :bootstrap_digest, :binary, null: false
      add :encrypted_grant, :binary
      add :permissions, {:array, :string}, null: false, default: []
      add :authority_digest, :string
      add :trace_access, :boolean, null: false, default: false
      add :status, :string, null: false, default: "pending"
      add :expires_at, :utc_datetime_usec, null: false
      add :grant_expires_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_admin_sessions, [:token_digest])
    create unique_index(:agent_admin_sessions, [:bootstrap_digest])
    create unique_index(:agent_admin_sessions, [:integration_id, :delegation_id])
    create unique_index(:agent_admin_sessions, [:id, :tenant_id])
    create index(:agent_admin_sessions, [:tenant_id])
    create index(:agent_admin_sessions, [:expires_at])

    create constraint(:agent_admin_sessions, :agent_admin_sessions_status_check,
             check: "status IN ('pending','ready','revoked')"
           )

    create table(:agent_admin_oauth_attempts, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :session_id, references(:agent_admin_sessions, type: :uuid, on_delete: :delete_all),
        null: false

      add :state_digest, :binary, null: false
      add :encrypted_verifier, :binary
      add :status, :string, null: false, default: "pending"
      add :expires_at, :utc_datetime_usec, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_admin_oauth_attempts, [:state_digest])
    create index(:agent_admin_oauth_attempts, [:session_id])
    create index(:agent_admin_oauth_attempts, [:expires_at])

    create table(:agent_admin_conversations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :tenant_id, references(:tenants, on_delete: :restrict), null: false

      add :session_id,
          references(:agent_admin_sessions,
            type: :uuid,
            with: [tenant_id: :tenant_id],
            on_delete: :restrict
          ),
          null: false

      add :status, :string, null: false, default: "active"
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_admin_conversations, [:id, :session_id, :tenant_id])
    create index(:agent_admin_conversations, [:session_id, :tenant_id])
    create index(:agent_admin_conversations, [:tenant_id])

    alter table(:agent_runs) do
      add :admin_session_id, :uuid

      add :admin_conversation_id,
          references(:agent_admin_conversations,
            type: :uuid,
            with: [admin_session_id: :session_id, tenant_id: :tenant_id],
            on_delete: :restrict
          )
    end

    create index(:agent_runs, [:admin_conversation_id, :admin_session_id, :tenant_id])

    create constraint(:agent_runs, :agent_runs_admin_binding_check,
             check: """
             CASE WHEN profile = 'admin' AND purpose IN ('chat','child') THEN
               admin_session_id IS NOT NULL AND admin_conversation_id IS NOT NULL
               AND chat_session_id IS NULL AND chat_turn_id IS NULL AND organization_id IS NULL
             ELSE admin_session_id IS NULL AND admin_conversation_id IS NULL END
             """
           )

    create table(:agent_admin_messages, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :conversation_id,
          references(:agent_admin_conversations, type: :uuid, on_delete: :delete_all), null: false

      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all)
      add :role, :string, null: false
      add :encrypted_content, :binary
      add :content_expires_at, :utc_datetime_usec, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:agent_admin_messages, [:conversation_id, :inserted_at])
    create index(:agent_admin_messages, [:run_id])
    create index(:agent_admin_messages, [:content_expires_at])

    create table(:agent_tool_approvals, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :restrict), null: false

      add :session_id, references(:agent_admin_sessions, type: :uuid, on_delete: :restrict),
        null: false

      add :operation_id, :uuid, null: false
      add :interrupt_id, :string, null: false
      add :tool_call_id, :string, null: false
      add :manifest_digest, :string, null: false
      add :authority_digest, :string, null: false
      add :action_digest, :string, null: false
      add :decision_digest, :binary, null: false
      add :encrypted_payload, :binary
      add :encrypted_native_nonce, :binary
      add :status, :string, null: false, default: "pending"
      add :expires_at, :utc_datetime_usec, null: false
      add :content_expires_at, :utc_datetime_usec, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_tool_approvals, [:operation_id])
    create unique_index(:agent_tool_approvals, [:run_id, :interrupt_id])
    create index(:agent_tool_approvals, [:session_id])
    create index(:agent_tool_approvals, [:content_expires_at])

    create table(:agent_tool_effects, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :root_id, references(:agent_runs, type: :uuid, on_delete: :restrict), null: false
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :restrict), null: false

      add :approval_id, references(:agent_tool_approvals, type: :uuid, on_delete: :restrict),
        null: false

      add :operation_id, :uuid, null: false
      add :action_digest, :string, null: false
      add :status, :string, null: false, default: "dispatching"
      add :evidence_source, :string
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_tool_effects, [:approval_id])
    create unique_index(:agent_tool_effects, [:operation_id])
    create index(:agent_tool_effects, [:root_id, :status])
    create index(:agent_tool_effects, [:run_id])

    create constraint(:agent_tool_effects, :agent_tool_effects_status_check,
             check: "status IN ('dispatching','unknown','applied','confirmed_not_applied')"
           )
  end
end
