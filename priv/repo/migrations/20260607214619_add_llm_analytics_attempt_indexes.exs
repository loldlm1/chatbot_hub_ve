defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddLlmAnalyticsAttemptIndexes do
  use Ecto.Migration

  def change do
    create index(:llm_attempts, [:tenant_id, :inserted_at],
             name: :llm_attempts_tenant_inserted_at_index
           )

    create index(:chat_turns, [:tenant_id, :inserted_at],
             name: :chat_turns_tenant_inserted_at_index
           )
  end
end
