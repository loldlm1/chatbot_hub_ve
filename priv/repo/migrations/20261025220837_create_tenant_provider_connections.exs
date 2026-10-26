defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateTenantProviderConnections do
  use Ecto.Migration

  def change do
    create table(:tenant_provider_connections, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :role, :text, null: false
      add :provider, :text, null: false
      add :auth_mode, :text, null: false
      add :model, :text, null: false
      add :enabled, :boolean, null: false, default: true
      add :state, :text, null: false, default: "ready"
      add :encrypted_credentials, :binary, null: false
      add :generation, :bigint, null: false, default: 1
      add :access_expires_at, :utc_datetime_usec
      add :lease_id, :uuid
      add :lease_expires_at, :utc_datetime_usec
      add :last_error, :text
      add :refreshed_at, :utc_datetime_usec
      add :account_fingerprint, :text
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:tenant_provider_connections, [:tenant_id, :role])

    create unique_index(:tenant_provider_connections, [:provider, :account_fingerprint],
             where: "account_fingerprint IS NOT NULL"
           )

    create constraint(:tenant_provider_connections, :provider_role_auth,
             check:
               "(role = 'primary' AND provider = 'openai' AND auth_mode IN ('oauth', 'api_key')) OR (role = 'fallback' AND provider = 'openrouter' AND auth_mode = 'api_key')"
           )

    create constraint(:tenant_provider_connections, :provider_generation, check: "generation > 0")

    create constraint(:tenant_provider_connections, :provider_state,
             check: "state IN ('ready','refreshing','refresh_uncertain','reconnect_required')"
           )

    create constraint(:tenant_provider_connections, :provider_lease,
             check:
               "(state = 'refreshing' AND lease_id IS NOT NULL AND lease_expires_at IS NOT NULL) OR (state <> 'refreshing' AND lease_id IS NULL AND lease_expires_at IS NULL)"
           )
  end
end
