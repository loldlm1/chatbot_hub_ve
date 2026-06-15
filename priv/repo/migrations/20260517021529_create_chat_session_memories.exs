defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateChatSessionMemories do
  use Ecto.Migration

  def change do
    create table(:chat_session_memories) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false

      add :normalized_intent, :string
      add :known_constraints, {:array, :map}, null: false, default: []
      add :products_discussed, {:array, :map}, null: false, default: []
      add :negative_catalog_findings, {:array, :map}, null: false, default: []
      add :unresolved_question, :string
      add :clarification_count, :integer, null: false, default: 0
      add :last_recommendation_summary, :text
      add :last_calculated_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:chat_session_memories, [:tenant_id, :chat_session_id],
             name: :chat_session_memories_tenant_session_index
           )

    create index(:chat_session_memories, [:tenant_id, :updated_at])

    create constraint(:chat_session_memories, :chat_session_memories_clarification_count_check,
             check: "clarification_count >= 0"
           )
  end
end
