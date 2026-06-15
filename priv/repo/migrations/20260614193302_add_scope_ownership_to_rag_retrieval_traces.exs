defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddScopeOwnershipToRagRetrievalTraces do
  use Ecto.Migration

  def change do
    alter table(:rag_retrieval_traces) do
      modify :tenant_id, :bigint, null: true
      add :scope_type, :string, null: false, default: "tenant"
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :nilify_all)
    end

    create index(:rag_retrieval_traces, [:scope_type, :assistant_id])
    create index(:rag_retrieval_traces, [:organization_id, :chat_session_id])
    create index(:rag_retrieval_traces, [:organization_id, :retrieval_mode])

    create constraint(:rag_retrieval_traces, :rag_retrieval_traces_scope_type_check,
             check: "scope_type IN ('tenant', 'organization')"
           )

    create constraint(:rag_retrieval_traces, :rag_retrieval_traces_owner_check,
             check: """
             (
               scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               scope_type = 'organization'
               AND tenant_id IS NULL
               AND organization_id IS NOT NULL
               AND assistant_id IS NOT NULL
             )
             """
           )
  end
end
