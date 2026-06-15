defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateRagChunks do
  use Ecto.Migration

  def change do
    create table(:rag_chunks) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :catalog_product_id, references(:catalog_products, on_delete: :delete_all)
      add :source_type, :string, null: false
      add :source_id, :string, null: false
      add :chunk_key, :string, null: false
      add :chunk_kind, :string, null: false
      add :chunk_status, :string, null: false, default: "active"
      add :content, :text, null: false
      add :content_hash, :binary, null: false
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :embedding, :vector, size: 384
      add :embedding_status, :string, null: false, default: "pending"
      add :embedding_model, :string
      add :embedding_dimensions, :integer
      add :embedded_at, :utc_datetime
      add :embedding_error, :string

      timestamps(type: :utc_datetime)
    end

    execute(
      """
      ALTER TABLE rag_chunks
      ADD COLUMN search_vector tsvector
      GENERATED ALWAYS AS (to_tsvector('simple', coalesce(content, ''))) STORED
      """,
      "ALTER TABLE rag_chunks DROP COLUMN search_vector"
    )

    create unique_index(
             :rag_chunks,
             [:tenant_id, :source_type, :source_id, :chunk_key],
             name: :rag_chunks_tenant_source_chunk_key_index
           )

    create index(:rag_chunks, [:tenant_id, :chunk_status])
    create index(:rag_chunks, [:tenant_id, :source_type, :source_id])
    create index(:rag_chunks, [:tenant_id, :catalog_product_id])
    create index(:rag_chunks, [:tenant_id, :embedding_status])
    create index(:rag_chunks, [:content_hash])

    execute(
      """
      CREATE INDEX rag_chunks_search_vector_index
      ON rag_chunks
      USING gin (search_vector)
      """,
      "DROP INDEX rag_chunks_search_vector_index"
    )

    execute(
      """
      CREATE INDEX rag_chunks_embedding_hnsw_index
      ON rag_chunks
      USING hnsw (embedding vector_cosine_ops)
      WHERE embedding IS NOT NULL
      """,
      "DROP INDEX rag_chunks_embedding_hnsw_index"
    )

    create constraint(:rag_chunks, :rag_chunks_source_type_check,
             check: "source_type IN ('catalog_product')"
           )

    create constraint(:rag_chunks, :rag_chunks_chunk_status_check,
             check: "chunk_status IN ('active', 'deleted')"
           )

    create constraint(:rag_chunks, :rag_chunks_embedding_status_check,
             check: "embedding_status IN ('pending', 'ready', 'failed', 'skipped')"
           )

    create constraint(:rag_chunks, :rag_chunks_embedding_dimensions_positive_check,
             check: "embedding_dimensions IS NULL OR embedding_dimensions > 0"
           )
  end
end
