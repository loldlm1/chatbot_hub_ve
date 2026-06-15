defmodule AgenticAssistantPlatformVe.RAG.Chunk do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @source_types ~w(catalog_product)
  @chunk_statuses ~w(active deleted)
  @embedding_statuses ~w(pending ready failed skipped)

  schema "rag_chunks" do
    field :source_type, :string
    field :source_id, :string
    field :chunk_key, :string
    field :chunk_kind, :string
    field :chunk_status, :string, default: "active"
    field :content, :string
    field :content_hash, :binary
    field :metadata, :map, default: %{}
    field :embedding, Pgvector.Ecto.Vector
    field :embedding_status, :string, default: "pending"
    field :embedding_model, :string
    field :embedding_dimensions, :integer
    field :embedded_at, :utc_datetime
    field :embedding_error, :string

    belongs_to :tenant, Tenant
    belongs_to :catalog_product, ProductDocument

    timestamps(type: :utc_datetime)
  end

  def source_types, do: @source_types
  def chunk_statuses, do: @chunk_statuses
  def embedding_statuses, do: @embedding_statuses

  def changeset(chunk, attrs) do
    chunk
    |> cast(attrs, [
      :tenant_id,
      :catalog_product_id,
      :source_type,
      :source_id,
      :chunk_key,
      :chunk_kind,
      :chunk_status,
      :content,
      :content_hash,
      :metadata,
      :embedding,
      :embedding_status,
      :embedding_model,
      :embedding_dimensions,
      :embedded_at,
      :embedding_error
    ])
    |> validate_required([
      :tenant_id,
      :source_type,
      :source_id,
      :chunk_key,
      :chunk_kind,
      :chunk_status,
      :content,
      :content_hash,
      :metadata,
      :embedding_status
    ])
    |> validate_common()
  end

  def embedding_changeset(chunk, attrs) do
    chunk
    |> cast(attrs, [
      :embedding,
      :embedding_status,
      :embedding_model,
      :embedding_dimensions,
      :embedded_at,
      :embedding_error
    ])
    |> validate_required([:embedding_status])
    |> validate_inclusion(:embedding_status, @embedding_statuses)
    |> validate_length(:embedding_model, max: 160)
    |> validate_length(:embedding_error, max: 500)
    |> validate_number(:embedding_dimensions, greater_than: 0)
    |> check_constraint(:embedding_status, name: :rag_chunks_embedding_status_check)
    |> check_constraint(:embedding_dimensions,
      name: :rag_chunks_embedding_dimensions_positive_check
    )
  end

  defp validate_common(changeset) do
    changeset
    |> validate_length(:source_type, max: 80)
    |> validate_length(:source_id, min: 1, max: 255)
    |> validate_length(:chunk_key, min: 1, max: 255)
    |> validate_length(:chunk_kind, min: 1, max: 80)
    |> validate_length(:content, min: 1)
    |> validate_change(:content_hash, fn :content_hash, value ->
      if is_binary(value) and byte_size(value) == 32 do
        []
      else
        [content_hash: "must be a SHA-256 binary"]
      end
    end)
    |> validate_length(:embedding_model, max: 160)
    |> validate_length(:embedding_error, max: 500)
    |> validate_inclusion(:source_type, @source_types)
    |> validate_inclusion(:chunk_status, @chunk_statuses)
    |> validate_inclusion(:embedding_status, @embedding_statuses)
    |> validate_number(:embedding_dimensions, greater_than: 0)
    |> validate_change(:metadata, fn :metadata, metadata ->
      if is_map(metadata), do: [], else: [metadata: "must be a map"]
    end)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:catalog_product_id)
    |> unique_constraint(
      [:tenant_id, :source_type, :source_id, :chunk_key],
      name: :rag_chunks_tenant_source_chunk_key_index
    )
    |> check_constraint(:source_type, name: :rag_chunks_source_type_check)
    |> check_constraint(:chunk_status, name: :rag_chunks_chunk_status_check)
    |> check_constraint(:embedding_status, name: :rag_chunks_embedding_status_check)
    |> check_constraint(:embedding_dimensions,
      name: :rag_chunks_embedding_dimensions_positive_check
    )
  end
end
