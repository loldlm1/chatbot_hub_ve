defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateChatSessions do
  use Ecto.Migration

  def change do
    create table(:chat_sessions) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :public_id, :string, null: false
      add :status, :string, null: false, default: "active"
      add :origin, :string, null: false
      add :anonymous_ref, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :last_seen_at, :utc_datetime, null: false
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:chat_sessions, [:public_id])
    create index(:chat_sessions, [:tenant_id, :status])
    create index(:chat_sessions, [:tenant_id, :public_id])
    create index(:chat_sessions, [:last_seen_at])
    create index(:chat_sessions, [:expires_at])

    create constraint(:chat_sessions, :chat_sessions_status_check,
             check: "status IN ('active', 'closed', 'expired')"
           )
  end
end
