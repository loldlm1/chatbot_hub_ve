defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateChatMessages do
  use Ecto.Migration

  def change do
    create table(:chat_messages) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :role, :string, null: false
      add :sequence, :integer, null: false
      add :content_redacted, :text, null: false
      add :content_hash, :binary, null: false
      add :redaction_metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :retention_until, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:chat_messages, [:chat_session_id, :sequence])
    create index(:chat_messages, [:tenant_id, :chat_session_id])
    create index(:chat_messages, [:retention_until])

    create constraint(:chat_messages, :chat_messages_role_check,
             check: "role IN ('user', 'assistant', 'system')"
           )

    create constraint(:chat_messages, :chat_messages_sequence_positive_check,
             check: "sequence > 0"
           )
  end
end
