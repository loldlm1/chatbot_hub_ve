defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateLlmAttempts do
  use Ecto.Migration

  def change do
    create table(:llm_attempts) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :user_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :assistant_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :provider, :string, null: false
      add :model, :string, null: false
      add :status, :string, null: false
      add :attempt_number, :integer, null: false
      add :input_hash, :binary, null: false
      add :input_message_count, :integer, null: false
      add :latency_ms, :integer
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :estimated_cost_micros, :integer
      add :error_type, :string
      add :error_message, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create index(:llm_attempts, [:tenant_id, :chat_session_id])
    create index(:llm_attempts, [:tenant_id, :user_message_id])
    create index(:llm_attempts, [:tenant_id, :status])
    create index(:llm_attempts, [:inserted_at])

    create constraint(:llm_attempts, :llm_attempts_status_check,
             check: "status IN ('started', 'succeeded', 'failed', 'retrying')"
           )

    create constraint(:llm_attempts, :llm_attempts_attempt_number_positive_check,
             check: "attempt_number > 0"
           )

    create constraint(:llm_attempts, :llm_attempts_input_message_count_nonnegative_check,
             check: "input_message_count >= 0"
           )
  end
end
