defmodule AgenticAssistantPlatformVe.Repo.Migrations.BindAgentRunsToNativeStore do
  use Ecto.Migration

  def change do
    alter table(:agent_runs) do
      add :commerce_store_id, :string
      add :commerce_issuer, :text
    end

    execute(
      """
      UPDATE agent_runs r SET commerce_store_id=s.store_id, commerce_issuer=i.issuer
      FROM agent_admin_sessions s JOIN agent_admin_integrations i ON i.id=s.integration_id
      WHERE r.admin_session_id=s.id AND r.tenant_id=s.tenant_id
      """,
      "SELECT 1"
    )

    create index(:agent_runs, [:tenant_id, :commerce_store_id, :commerce_issuer])
  end
end
