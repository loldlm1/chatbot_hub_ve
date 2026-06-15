defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateChatSessionSummaries do
  use Ecto.Migration

  def change do
    create table(:chat_session_summaries) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :status, :string, null: false
      add :reason, :string, null: false
      add :summary_text_redacted, :text, null: false
      add :source_message_count, :integer, null: false
      add :source_token_estimate, :integer, null: false
      add :summary_token_estimate, :integer, null: false
      add :source_start_sequence, :integer
      add :source_end_sequence, :integer
      add :source_started_at, :utc_datetime
      add :source_ended_at, :utc_datetime
      add :provider, :string, null: false
      add :model, :string, null: false
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create index(:chat_session_summaries, [:tenant_id, :chat_session_id])
    create index(:chat_session_summaries, [:tenant_id, :status])
    create index(:chat_session_summaries, [:chat_session_id, :source_end_sequence])
    create index(:chat_session_summaries, [:inserted_at])

    create unique_index(:chat_session_summaries, [:chat_session_id],
             name: :chat_session_summaries_current_unique_index,
             where: "status = 'current'"
           )

    create constraint(:chat_session_summaries, :chat_session_summaries_status_check,
             check: "status IN ('current', 'superseded', 'failed')"
           )

    create constraint(:chat_session_summaries, :chat_session_summaries_reason_check,
             check: "reason IN ('scheduled', 'forced', 'manual', 'repair', 'local_fallback')"
           )

    create constraint(
             :chat_session_summaries,
             :chat_session_summaries_source_message_count_nonnegative_check,
             check: "source_message_count >= 0"
           )

    create constraint(
             :chat_session_summaries,
             :chat_session_summaries_source_token_estimate_nonnegative_check,
             check: "source_token_estimate >= 0"
           )

    create constraint(
             :chat_session_summaries,
             :chat_session_summaries_summary_token_estimate_nonnegative_check,
             check: "summary_token_estimate >= 0"
           )

    create constraint(
             :chat_session_summaries,
             :chat_session_summaries_source_sequence_order_check,
             check:
               "source_start_sequence IS NULL OR source_end_sequence IS NULL OR source_start_sequence <= source_end_sequence"
           )
  end
end
