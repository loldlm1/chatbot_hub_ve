defmodule AgenticAssistantPlatformVe.Repo.Migrations.BindNativeAgentMemoryCycles do
  use Ecto.Migration

  def change do
    create table(:agent_memory_cycles, primary_key: false) do
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), primary_key: true
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :agent_memory_session_id, references(:agent_memory_sessions, on_delete: :delete_all),
        null: false

      add :source_event_ids, {:array, :bigint}, null: false
      add :source_message_ids, {:array, :bigint}, null: false
      add :input_hash, :binary, null: false
      add :policy_hash, :binary, null: false
      add :policy_version, :integer, null: false, default: 1
      add :phase, :string, null: false, default: "queued"

      add :derivation_attempt_id,
          references(:agent_memory_reasoning_attempts, on_delete: :nilify_all)

      add :validation_attempt_id,
          references(:agent_memory_reasoning_attempts, on_delete: :nilify_all)

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(
             :agent_memory_cycles,
             [:agent_memory_session_id, :input_hash, :policy_hash],
             name: :agent_memory_cycles_source_policy_index
           )

    create constraint(:agent_memory_cycles, :agent_memory_cycles_projection_check,
             check:
               "policy_version = 1 AND cardinality(source_event_ids) BETWEEN 1 AND 24 AND cardinality(source_message_ids) BETWEEN 1 AND 48 AND octet_length(input_hash) = 32 AND octet_length(policy_hash) = 32 AND phase IN ('queued', 'memory_derivation', 'memory_validation', 'completed')"
           )

    alter table(:agent_memory_reasoning_attempts) do
      add :agent_run_id, references(:agent_runs, type: :uuid, on_delete: :nilify_all)
      add :agent_invocation_id, :uuid
    end

    create unique_index(:agent_memory_reasoning_attempts, [:agent_run_id, :attempt_type],
             where: "agent_run_id IS NOT NULL",
             name: :agent_memory_reasoning_run_phase_index
           )

    create unique_index(:agent_memory_reasoning_attempts, [:agent_invocation_id],
             where: "agent_invocation_id IS NOT NULL"
           )
  end
end
