defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddAgentMemorySourceMessageFingerprints do
  use Ecto.Migration

  def change do
    alter table(:agent_memory_cycles) do
      add :source_message_hash, :binary
    end

    # Older incomplete local cycles have no trustworthy historical fingerprint;
    # runtime authorization rejects them rather than manufacturing a backfill.
    create constraint(:agent_memory_cycles, :agent_memory_cycles_message_hash_check,
             check: "source_message_hash IS NULL OR octet_length(source_message_hash) = 32"
           )
  end
end
