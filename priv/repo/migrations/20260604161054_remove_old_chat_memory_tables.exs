defmodule AgenticAssistantPlatformVe.Repo.Migrations.RemoveOldChatMemoryTables do
  use Ecto.Migration

  def up do
    drop_if_exists table(:chat_session_summaries)
    drop_if_exists table(:chat_session_memories)
  end

  def down do
    raise """
    chat_session_memories and chat_session_summaries were development-stage legacy tables
    replaced by the agent_memory_* architecture. Restoring them requires reverting this
    Sprint 10 cleanup and the removed Chat memory/compaction service modules.
    """
  end
end
