defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateChatTurns do
  use Ecto.Migration

  def change do
    create table(:chat_turns) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :user_message_id, references(:chat_messages, on_delete: :delete_all), null: false
      add :assistant_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :public_id, :string, null: false
      add :client_turn_id, :string, null: false
      add :status, :string, null: false, default: "queued"
      add :public_status, :string, null: false, default: "searching"
      add :retry_count, :integer, null: false, default: 0
      add :error_type, :string
      add :error_message, :string
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:chat_turns, [:public_id])

    create unique_index(:chat_turns, [:tenant_id, :chat_session_id, :client_turn_id],
             name: :chat_turns_tenant_session_client_turn_index
           )

    create index(:chat_turns, [:tenant_id, :chat_session_id])
    create index(:chat_turns, [:tenant_id, :status])
    create index(:chat_turns, [:tenant_id, :user_message_id])
    create index(:chat_turns, [:inserted_at])

    create constraint(:chat_turns, :chat_turns_status_check,
             check: "status IN ('queued', 'running', 'completed', 'failed', 'cancelled')"
           )

    create constraint(:chat_turns, :chat_turns_public_status_check,
             check:
               "public_status IN ('searching', 'thinking', 'tool_running', 'completed', 'failed', 'cancelled')"
           )

    create constraint(:chat_turns, :chat_turns_retry_count_nonnegative_check,
             check: "retry_count >= 0"
           )
  end
end
