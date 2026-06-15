defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddEncryptedCredentialsToEcommerceConnectionSettings do
  use Ecto.Migration

  def change do
    alter table(:ecommerce_connection_settings) do
      add :encrypted_credential, :binary
      add :credential_source, :string, null: false, default: "none"
      add :credential_status, :string, null: false, default: "missing"
      add :credential_last_rotated_at, :utc_datetime
    end

    create index(:ecommerce_connection_settings, [:tenant_id, :credential_status])

    create constraint(
             :ecommerce_connection_settings,
             :ecommerce_connection_settings_credential_source_check,
             check: "credential_source IN ('none', 'encrypted', 'runtime_env_var')"
           )

    create constraint(
             :ecommerce_connection_settings,
             :ecommerce_connection_settings_credential_status_check,
             check: "credential_status IN ('missing', 'configured')"
           )

    execute(
      """
      UPDATE ecommerce_connection_settings
      SET credential_source = 'runtime_env_var',
          credential_status = 'configured'
      WHERE settings ? 'runtime_env_var'
        AND COALESCE(settings->>'runtime_env_var', '') <> ''
      """,
      """
      UPDATE ecommerce_connection_settings
      SET credential_source = 'none',
          credential_status = 'missing'
      WHERE encrypted_credential IS NULL
      """
    )
  end
end
