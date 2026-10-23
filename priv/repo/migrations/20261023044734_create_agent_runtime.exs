defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgentRuntime do
  use Ecto.Migration

  def change do
    create table(:agent_runs, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :root_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :parent_id, references(:agent_runs, type: :uuid, on_delete: :delete_all)
      add :tenant_id, references(:tenants, on_delete: :delete_all)
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all)
      add :conversation_key, :string, null: false
      add :profile, :string, null: false
      add :profile_version, :integer, null: false, default: 1
      add :purpose, :string, null: false, default: "chat"
      add :status, :string, null: false, default: "queued"
      add :fence, :bigint, null: false, default: 0
      add :lease_token, :uuid
      add :lease_until, :utc_datetime_usec
      add :queued_until, :utc_datetime_usec, null: false
      add :active_until, :utc_datetime_usec
      add :approval_until, :utc_datetime_usec
      add :remaining_active_ms, :bigint
      add :event_sequence, :bigint, null: false, default: 0
      add :provider_calls, :integer, null: false, default: 0
      add :tool_calls, :integer, null: false, default: 0
      add :child_count, :integer, null: false, default: 0
      add :terminal_reason, :string
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:agent_runs, :agent_runs_owner_check,
             check: "(tenant_id IS NOT NULL)::int + (organization_id IS NOT NULL)::int = 1"
           )

    create constraint(:agent_runs, :agent_runs_profile_check,
             check:
               "profile IN ('storefront', 'admin') AND purpose IN ('chat', 'proof', 'memory', 'child')"
           )

    create constraint(:agent_runs, :agent_runs_status_check,
             check:
               "status IN ('queued', 'running', 'awaiting_approval', 'blocked_unknown', 'completed', 'failed', 'cancelled', 'expired', 'unavailable')"
           )

    create constraint(:agent_runs, :agent_runs_counters_check,
             check:
               "fence >= 0 AND provider_calls >= 0 AND tool_calls >= 0 AND child_count >= 0 AND event_sequence >= 0"
           )

    create unique_index(:agent_runs, [:conversation_key],
             where:
               "parent_id IS NULL AND status IN ('queued', 'running', 'awaiting_approval', 'blocked_unknown')",
             name: :agent_runs_active_conversation_index
           )

    create index(:agent_runs, [:status, :lease_until])
    create index(:agent_runs, [:root_id])
    create index(:agent_runs, [:tenant_id, :inserted_at])
    create index(:agent_runs, [:organization_id, :inserted_at])

    create table(:agent_run_events) do
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :sequence, :bigint, null: false
      add :kind, :string, null: false
      add :data, :map, null: false, default: %{}
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:agent_run_events, [:run_id, :sequence])

    create table(:agent_checkpoints) do
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :namespace, :text, null: false, default: ""
      add :checkpoint_id, :string, null: false
      add :parent_id, :string
      add :envelope_version, :integer, null: false, default: 1
      add :profile_version, :integer, null: false
      add :payload, :binary, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:agent_checkpoints, [:run_id, :namespace, :checkpoint_id])

    create table(:agent_checkpoint_writes) do
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :namespace, :text, null: false, default: ""
      add :checkpoint_id, :string, null: false
      add :task_id, :string, null: false
      add :index, :integer, null: false
      add :channel, :string, null: false
      add :task_path, :text, null: false, default: ""
      add :payload, :binary, null: false
    end

    create unique_index(
             :agent_checkpoint_writes,
             [:run_id, :namespace, :checkpoint_id, :task_id, :index],
             name: :agent_checkpoint_writes_identity_index
           )
  end
end
