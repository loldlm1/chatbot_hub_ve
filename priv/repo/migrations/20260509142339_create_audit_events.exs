defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAuditEvents do
  use Ecto.Migration

  def change do
    create table(:audit_events) do
      add :accounts_user_id, references(:accounts_users, on_delete: :nilify_all)
      add :tenant_id, references(:tenants, on_delete: :nilify_all)
      add :action, :string, null: false
      add :target_type, :string
      add :target_id, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :ip, :string
      add :user_agent, :string

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:audit_events, [:accounts_user_id])
    create index(:audit_events, [:tenant_id])
    create index(:audit_events, [:action])
    create index(:audit_events, [:target_type, :target_id])
    create index(:audit_events, [:inserted_at])
  end
end
