defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateApiKeys do
  use Ecto.Migration

  def change do
    create table(:api_keys) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :token_type, :string, null: false
      add :token_prefix, :string, null: false
      add :token_digest, :binary, null: false
      add :scopes, {:array, :string}, null: false, default: []
      add :status, :string, null: false, default: "active"
      add :expires_at, :utc_datetime
      add :last_used_at, :utc_datetime
      add :revoked_at, :utc_datetime
      add :rotated_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    alter table(:api_keys) do
      add :replaced_by_id, references(:api_keys, on_delete: :nilify_all)
    end

    create unique_index(:api_keys, [:token_digest])
    create index(:api_keys, [:tenant_id])
    create index(:api_keys, [:tenant_id, :token_type, :status])
    create index(:api_keys, [:replaced_by_id])

    create constraint(:api_keys, :api_keys_token_type_check,
             check: "token_type IN ('widget', 'integration', 'admin')"
           )

    create constraint(:api_keys, :api_keys_status_check, check: "status IN ('active', 'revoked')")
  end
end
