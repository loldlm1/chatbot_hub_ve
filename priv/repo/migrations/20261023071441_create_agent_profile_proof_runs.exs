defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgentProfileProofRuns do
  use Ecto.Migration

  def change do
    create table(:agent_profile_proof_runs, primary_key: false) do
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), primary_key: true

      add :connection_id, references(:agent_provider_connections, on_delete: :delete_all),
        null: false

      add :owner_id, references(:accounts_users, on_delete: :delete_all), null: false
      add :session_id, :bigint, null: false
      add :auth_version, :bigint, null: false
      add :selection_digest, :binary, null: false
      add :expires_at, :utc_datetime_usec, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:agent_profile_proof_runs, [:connection_id])
  end
end
