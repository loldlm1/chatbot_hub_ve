defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddAgentTraceContentLifecycle do
  use Ecto.Migration

  def change do
    alter table(:agent_runs) do
      add :content_expires_at, :utc_datetime_usec,
        default: fragment("(now() AT TIME ZONE 'utc') + interval '30 days'")
    end

    execute(
      "UPDATE agent_runs SET content_expires_at = inserted_at + interval '30 days'",
      "SELECT 1"
    )

    alter table(:agent_runs) do
      modify :content_expires_at, :utc_datetime_usec,
        null: false,
        from: {:utc_datetime_usec, null: true}
    end

    create index(:agent_runs, [:content_expires_at])
    create unique_index(:agent_run_events, [:id, :run_id])

    create table(:agent_trace_contents) do
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false

      add :event_id,
          references(:agent_run_events, with: [run_id: :run_id], on_delete: :delete_all),
          null: false

      add :encrypted_body, :binary, null: false
      add :expires_at, :utc_datetime_usec, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:agent_trace_contents, [:event_id])
    create index(:agent_trace_contents, [:expires_at])
  end
end
