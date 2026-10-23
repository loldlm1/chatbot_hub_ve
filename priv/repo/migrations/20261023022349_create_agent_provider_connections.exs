defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgentProviderConnections do
  use Ecto.Migration

  def change do
    create table(:agent_provider_installations, primary_key: false) do
      add :id, :integer, primary_key: true
      add :host_uuid, :uuid, null: false
    end

    create constraint(:agent_provider_installations, :one_provider_installation, check: "id = 1")

    create table(:agent_provider_connections) do
      add :tenant_id, references(:tenants, on_delete: :delete_all)
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :provider, :text, null: false
      add :auth_mode, :text, null: false
      add :encrypted_credentials, :binary
      add :status, :text, null: false, default: "pending_proof"
      add :auth_version, :bigint, null: false, default: 1
      add :subject_digest, :binary
      add :catalog, :map, null: false, default: %{}
      add :selections, :map, null: false, default: %{}
      add :proofs, :map, null: false, default: %{}
      add :expires_at, :utc_datetime
      add :refresh_lease, :uuid
      add :refresh_until, :utc_datetime_usec
      timestamps(type: :utc_datetime)
    end

    create constraint(:agent_provider_connections, :agent_provider_owner_xor,
             check: "(tenant_id IS NULL) <> (organization_id IS NULL)"
           )

    create constraint(:agent_provider_connections, :agent_provider_valid_auth,
             check:
               "provider IN ('openai', 'openrouter') AND auth_mode IN ('api_key', 'oauth') AND (auth_mode <> 'oauth' OR provider = 'openai')"
           )

    create constraint(:agent_provider_connections, :agent_provider_valid_status,
             check:
               "status IN ('pending_proof', 'ready', 'disabled', 'reauthorization_required') AND auth_version > 0"
           )

    create unique_index(:agent_provider_connections, [:tenant_id, :provider],
             where: "tenant_id IS NOT NULL"
           )

    create unique_index(:agent_provider_connections, [:organization_id, :provider],
             where: "organization_id IS NOT NULL"
           )

    create unique_index(:agent_provider_connections, [:subject_digest],
             where: "subject_digest IS NOT NULL AND status <> 'disabled'"
           )

    create table(:agent_oauth_attempts) do
      add :owner_id, references(:accounts_users, on_delete: :delete_all), null: false
      add :session_id, references(:accounts_user_tokens, on_delete: :delete_all), null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all)
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :connection_id, references(:agent_provider_connections, on_delete: :delete_all)
      add :connection_version, :bigint
      add :state_digest, :binary, null: false
      add :encrypted_payload, :binary, null: false
      add :status, :text, null: false, default: "pending"
      add :expires_at, :utc_datetime, null: false
      timestamps(type: :utc_datetime)
    end

    create constraint(:agent_oauth_attempts, :agent_oauth_owner_xor,
             check: "(tenant_id IS NULL) <> (organization_id IS NULL)"
           )

    create constraint(:agent_oauth_attempts, :agent_oauth_valid_status,
             check: "status IN ('pending', 'exchanging', 'completed', 'rejected')"
           )

    create unique_index(:agent_oauth_attempts, [:state_digest])
    create index(:agent_oauth_attempts, [:session_id])
    create index(:agent_oauth_attempts, [:owner_id])
    create index(:agent_oauth_attempts, [:tenant_id])
    create index(:agent_oauth_attempts, [:organization_id])
    create index(:agent_oauth_attempts, [:connection_id])
    create index(:agent_oauth_attempts, [:expires_at])
  end
end
