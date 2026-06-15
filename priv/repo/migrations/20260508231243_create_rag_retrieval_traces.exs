defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateRagRetrievalTraces do
  use Ecto.Migration

  def change do
    create table(:rag_retrieval_traces) do
      add :public_id, :string, null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :user_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :assistant_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :llm_attempt_id, references(:llm_attempts, on_delete: :nilify_all)
      add :query_hash, :binary, null: false
      add :query_redacted, :text
      add :retrieval_mode, :string, null: false
      add :top_k, :integer, null: false
      add :result_count, :integer, null: false
      add :live_facts_status, :string, null: false, default: "skipped"
      add :items, {:array, :map}, null: false, default: []
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:rag_retrieval_traces, [:public_id])

    create index(:rag_retrieval_traces, [:tenant_id, :chat_session_id, :user_message_id],
             name: :rag_traces_tenant_session_user_msg_index
           )

    create index(:rag_retrieval_traces, [:tenant_id, :retrieval_mode])
    create index(:rag_retrieval_traces, [:inserted_at])

    create constraint(:rag_retrieval_traces, :rag_retrieval_traces_public_id_format_check,
             check: "public_id ~ '^rag_trace_[A-Za-z0-9_-]+$'"
           )

    create constraint(:rag_retrieval_traces, :rag_retrieval_traces_retrieval_mode_check,
             check: "retrieval_mode IN ('none', 'lexical', 'vector', 'hybrid')"
           )

    create constraint(:rag_retrieval_traces, :rag_retrieval_traces_live_facts_status_check,
             check:
               "live_facts_status IN ('skipped', 'unavailable', 'succeeded', 'failed', 'partial')"
           )

    create constraint(:rag_retrieval_traces, :rag_retrieval_traces_top_k_positive_check,
             check: "top_k > 0"
           )

    create constraint(:rag_retrieval_traces, :rag_retrieval_traces_result_count_nonnegative_check,
             check: "result_count >= 0"
           )
  end
end
