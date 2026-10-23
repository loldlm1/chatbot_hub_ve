defmodule AgenticAssistantPlatformVe.Repo.Migrations.BindAgentRunsToChatTurnGenerations do
  use Ecto.Migration

  def change do
    alter table(:agent_runs) do
      add :chat_turn_id, references(:chat_turns, on_delete: :delete_all)
      add :turn_generation, :integer
    end

    create unique_index(:agent_runs, [:chat_turn_id, :turn_generation],
             where: "chat_turn_id IS NOT NULL"
           )

    create constraint(:agent_runs, :agent_runs_turn_binding_check,
             check:
               "(chat_turn_id IS NULL AND turn_generation IS NULL) OR (chat_turn_id IS NOT NULL AND turn_generation IS NOT NULL AND turn_generation >= 0 AND parent_id IS NULL AND purpose = 'chat')"
           )
  end
end
