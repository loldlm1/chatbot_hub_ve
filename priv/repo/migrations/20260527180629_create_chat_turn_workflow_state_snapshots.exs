defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateChatTurnWorkflowStateSnapshots do
  use Ecto.Migration

  def change do
    create table(:chat_turn_workflow_state_snapshots) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :chat_turn_id, references(:chat_turns, on_delete: :delete_all), null: false

      add :chat_turn_workflow_step_id,
          references(:chat_turn_workflow_steps, on_delete: :nilify_all)

      add :llm_attempt_id, references(:llm_attempts, on_delete: :nilify_all)

      add :phase, :string, null: false
      add :phase_index, :integer, null: false
      add :state_version, :string, null: false
      add :state_hash, :string, null: false
      add :snapshot, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create index(
             :chat_turn_workflow_state_snapshots,
             [:tenant_id, :chat_session_id, :chat_turn_id, :phase_index],
             name: :chat_turn_workflow_state_snapshots_tenant_session_turn_index
           )

    create index(:chat_turn_workflow_state_snapshots, [:tenant_id, :llm_attempt_id],
             name: :chat_turn_workflow_state_snapshots_tenant_attempt_index
           )

    create index(
             :chat_turn_workflow_state_snapshots,
             [:tenant_id, :chat_turn_workflow_step_id],
             name: :chat_turn_workflow_state_snapshots_tenant_step_index
           )

    create index(:chat_turn_workflow_state_snapshots, [:expires_at],
             name: :chat_turn_workflow_state_snapshots_expires_at_index
           )

    create constraint(
             :chat_turn_workflow_state_snapshots,
             :chat_turn_workflow_state_snapshots_phase_check,
             check: "phase IN ('planner', 'tool_orchestrator', 'final_answer')"
           )

    create constraint(
             :chat_turn_workflow_state_snapshots,
             :chat_turn_workflow_state_snapshots_phase_index_positive_check,
             check: "phase_index > 0"
           )

    create constraint(
             :chat_turn_workflow_state_snapshots,
             :chat_turn_workflow_state_snapshots_state_version_length_check,
             check: "length(state_version) BETWEEN 1 AND 80"
           )

    create constraint(
             :chat_turn_workflow_state_snapshots,
             :chat_turn_workflow_state_snapshots_state_hash_check,
             check: "state_hash ~ '^[a-f0-9]{64}$'"
           )

    create constraint(
             :chat_turn_workflow_state_snapshots,
             :chat_turn_workflow_state_snapshots_json_size_check,
             check: "pg_column_size(snapshot) <= 32768 AND pg_column_size(metadata) <= 8192"
           )
  end
end
