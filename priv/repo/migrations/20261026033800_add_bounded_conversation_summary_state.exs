defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddBoundedConversationSummaryState do
  use Ecto.Migration

  def change do
    execute "SET LOCAL lock_timeout = '5s'", "SET LOCAL lock_timeout = '5s'"

    alter table(:chat_sessions) do
      add :conversation_version, :bigint, null: false, default: 1
      add :next_turn_sequence, :bigint, null: false, default: 1
      add :summary_redacted, :text
      add :summary_covered_sequence, :bigint
      add :summary_version, :bigint
      add :summary_expires_at, :utc_datetime
    end

    alter table(:chat_turns) do
      add :attempt_generation, :integer, null: false, default: 0
      add :conversation_version, :bigint
      add :cancel_requested_at, :utc_datetime
      add :last_retry_key, :string, size: 160
    end

    create constraint(:chat_sessions, :chat_sessions_version_positive,
             check: "conversation_version > 0 AND next_turn_sequence > 0"
           )

    create constraint(:chat_sessions, :chat_sessions_summary_bounded,
             check:
               "(summary_redacted IS NULL AND summary_covered_sequence IS NULL AND summary_version IS NULL AND summary_expires_at IS NULL) OR (summary_redacted IS NOT NULL AND summary_covered_sequence IS NOT NULL AND summary_version IS NOT NULL AND summary_expires_at IS NOT NULL AND octet_length(summary_redacted) BETWEEN 1 AND 600 AND summary_covered_sequence > 0 AND summary_version > 0 AND summary_version <= conversation_version AND summary_expires_at <= expires_at)"
           )

    create constraint(:chat_turns, :chat_turns_attempt_generation_bounded,
             check: "attempt_generation BETWEEN 0 AND 1000"
           )
  end
end
