defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddDurableChatTurnEvents do
  use Ecto.Migration

  def change do
    execute("SET LOCAL lock_timeout = '5s'", "SET LOCAL lock_timeout = '5s'")

    alter table(:chat_sessions) do
      add :capability_digest, :binary
    end

    create constraint(:chat_sessions, :chat_sessions_capability_digest,
             check: "capability_digest IS NULL OR octet_length(capability_digest) = 32"
           )

    alter table(:chat_turns) do
      add :event_count, :integer, null: false, default: 0
      add :event_bytes, :integer, null: false, default: 0
      add :event_text_bytes, :integer, null: false, default: 0
    end

    create constraint(:chat_turns, :chat_turns_event_bounds,
             check:
               "event_count BETWEEN 0 AND 8192 AND event_bytes BETWEEN 0 AND 1048576 AND event_text_bytes BETWEEN 0 AND 8000"
           )

    create unique_index(:chat_sessions, [:tenant_id, :id], name: :chat_sessions_event_owner)

    create unique_index(:chat_turns, [:tenant_id, :chat_session_id, :id],
             name: :chat_turns_event_owner
           )

    create table(:chat_turn_events) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, :bigint, null: false
      add :chat_turn_id, :bigint, null: false
      add :attempt, :integer, null: false
      add :generation, :integer, null: false
      add :type, :string, null: false
      add :terminal, :boolean, null: false, default: false
      add :payload, :map, null: false, default: %{}
      add :retention_until, :utc_datetime, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    execute(
      "ALTER TABLE chat_turn_events ADD CONSTRAINT chat_turn_events_session_owner FOREIGN KEY (tenant_id,chat_session_id) REFERENCES chat_sessions(tenant_id,id) ON DELETE CASCADE",
      "ALTER TABLE chat_turn_events DROP CONSTRAINT chat_turn_events_session_owner"
    )

    execute(
      "ALTER TABLE chat_turn_events ADD CONSTRAINT chat_turn_events_turn_owner FOREIGN KEY (tenant_id,chat_session_id,chat_turn_id) REFERENCES chat_turns(tenant_id,chat_session_id,id) ON DELETE CASCADE",
      "ALTER TABLE chat_turn_events DROP CONSTRAINT chat_turn_events_turn_owner"
    )

    create constraint(:chat_turn_events, :chat_turn_events_type,
             check:
               "type IN ('turn.started','text.delta','tool.started','tool.completed','turn.completed','turn.failed','turn.cancelled') AND terminal = (type IN ('turn.completed','turn.failed','turn.cancelled'))"
           )

    create constraint(:chat_turn_events, :chat_turn_events_bounds,
             check:
               "attempt BETWEEN 1 AND 1001 AND generation BETWEEN 0 AND 1000 AND jsonb_typeof(payload) = 'object' AND octet_length(payload::text) <= 24576 AND retention_until <= inserted_at + INTERVAL '7 days'"
           )

    create unique_index(:chat_turn_events, [:tenant_id, :chat_turn_id, :attempt],
             where: "terminal",
             name: :chat_turn_events_one_terminal
           )

    create index(:chat_turn_events, [:tenant_id, :chat_session_id, :chat_turn_id, :attempt, :id],
             name: :chat_turn_events_replay
           )

    create index(:chat_turn_events, [:retention_until])
  end
end
