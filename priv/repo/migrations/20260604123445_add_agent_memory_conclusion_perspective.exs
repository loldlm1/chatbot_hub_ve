defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddAgentMemoryConclusionPerspective do
  use Ecto.Migration

  def change do
    alter table(:agent_memory_conclusions) do
      add :observer_peer_id, references(:agent_memory_peers, on_delete: :nilify_all)
      add :observed_peer_id, references(:agent_memory_peers, on_delete: :nilify_all)
    end

    create index(:agent_memory_conclusions, [:tenant_id, :observed_peer_id, :conclusion_type],
             name: :agent_memory_conclusions_tenant_observed_type_index
           )

    create index(:agent_memory_conclusions, [:tenant_id, :observer_peer_id, :observed_peer_id],
             name: :agent_memory_conclusions_tenant_perspective_index
           )
  end
end
