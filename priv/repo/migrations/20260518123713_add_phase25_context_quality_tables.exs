defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddPhase25ContextQualityTables do
  use Ecto.Migration

  def change do
    alter table(:chat_session_memories) do
      add :active_intent, :string
      add :prior_topics, {:array, :map}, null: false, default: []
      add :durable_facts, {:array, :map}, null: false, default: []
      add :unresolved_questions, {:array, :map}, null: false, default: []
    end

    create table(:llm_attempt_context_manifests) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :llm_attempt_id, references(:llm_attempts, on_delete: :delete_all), null: false

      add :workflow_phase, :string, null: false
      add :prompt_hash, :binary, null: false
      add :input_message_count, :integer, null: false
      add :input_token_estimate, :integer, null: false
      add :layers, {:array, :map}, null: false, default: []
      add :source_tokens, :map, null: false, default: fragment("'{}'::jsonb")
      add :memory_snapshot, :map, null: false, default: fragment("'{}'::jsonb")
      add :summary_snapshot, :map, null: false, default: fragment("'{}'::jsonb")
      add :transcript_range, :map, null: false, default: fragment("'{}'::jsonb")
      add :recall, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:llm_attempt_context_manifests, [:llm_attempt_id],
             name: :llm_attempt_context_manifests_attempt_index
           )

    create index(:llm_attempt_context_manifests, [:tenant_id, :chat_session_id])

    create constraint(
             :llm_attempt_context_manifests,
             :llm_attempt_context_manifests_input_message_count_nonnegative_check,
             check: "input_message_count >= 0"
           )

    create constraint(
             :llm_attempt_context_manifests,
             :llm_attempt_context_manifests_input_token_estimate_nonnegative_check,
             check: "input_token_estimate >= 0"
           )
  end
end
