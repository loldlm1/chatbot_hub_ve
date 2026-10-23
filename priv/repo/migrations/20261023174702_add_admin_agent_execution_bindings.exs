defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddAdminAgentExecutionBindings do
  use Ecto.Migration

  def change do
    alter table(:agent_runs) do
      add :admin_manifest_digest, :string
    end

    create table(:agent_child_bindings, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :parent_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :child_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :task_digest, :binary, null: false
      add :input_digest, :binary, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:agent_child_bindings, [:parent_id, :task_digest])
    create unique_index(:agent_child_bindings, [:child_id])

    create unique_index(:agent_runs, [:id, :root_id])
    create unique_index(:agent_tool_approvals, [:id, :run_id, :operation_id, :action_digest])

    execute """
            ALTER TABLE agent_tool_effects ADD CONSTRAINT agent_tool_effects_run_root_fkey
            FOREIGN KEY (run_id, root_id) REFERENCES agent_runs(id, root_id) ON DELETE RESTRICT
            """,
            "ALTER TABLE agent_tool_effects DROP CONSTRAINT agent_tool_effects_run_root_fkey"

    execute """
            ALTER TABLE agent_tool_effects ADD CONSTRAINT agent_tool_effects_approval_binding_fkey
            FOREIGN KEY (approval_id, run_id, operation_id, action_digest)
            REFERENCES agent_tool_approvals(id, run_id, operation_id, action_digest) ON DELETE RESTRICT
            """,
            "ALTER TABLE agent_tool_effects DROP CONSTRAINT agent_tool_effects_approval_binding_fkey"
  end
end
