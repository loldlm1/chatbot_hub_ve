defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateLlmToolLoopAudits do
  use Ecto.Migration

  def change do
    create table(:llm_tool_loop_audits) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :user_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :llm_attempt_id, references(:llm_attempts, on_delete: :delete_all), null: false

      add :workflow_phase, :string, null: false
      add :native_tool_round, :integer, null: false, default: 0
      add :evidence_status, :string
      add :tool_names, {:array, :string}, null: false, default: []
      add :summary_redacted, :map, null: false, default: fragment("'{}'::jsonb")
      add :conclusion_sha256, :string
      add :conclusion_redacted, :text
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:llm_tool_loop_audits, [:tenant_id, :chat_session_id],
             name: :llm_tool_loop_audits_tenant_session_index
           )

    create index(:llm_tool_loop_audits, [:tenant_id, :llm_attempt_id],
             name: :llm_tool_loop_audits_tenant_attempt_index
           )

    create index(:llm_tool_loop_audits, [:expires_at],
             name: :llm_tool_loop_audits_expires_at_index
           )

    create constraint(:llm_tool_loop_audits, :llm_tool_loop_audits_round_check,
             check: "native_tool_round >= 0"
           )

    create constraint(:llm_tool_loop_audits, :llm_tool_loop_audits_phase_check,
             check: "workflow_phase IN ('tool_orchestrator', 'native_tool_loop')"
           )

    create constraint(
             :llm_tool_loop_audits,
             :llm_tool_loop_audits_conclusion_length_check,
             check: "conclusion_redacted IS NULL OR length(conclusion_redacted) <= 1200"
           )
  end
end
