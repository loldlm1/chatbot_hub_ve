defmodule AgenticAssistantPlatformVe.Repo.Migrations.AlignChatSessionMemoryTextColumns do
  use Ecto.Migration

  def change do
    alter table(:chat_session_memories) do
      modify :normalized_intent, :text, from: :string
      modify :active_intent, :text, from: :string
      modify :unresolved_question, :text, from: :string
    end
  end
end
