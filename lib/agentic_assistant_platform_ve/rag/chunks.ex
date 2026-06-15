defmodule AgenticAssistantPlatformVe.RAG.Chunks do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.RAG.Chunkers.CatalogProduct
  alias AgenticAssistantPlatformVe.RAG.Embeddings
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Error
  alias AgenticAssistantPlatformVe.RAG.RetrievalScope
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def list_chunks(%Scope{} = scope, opts \\ []) do
    Chunk
    |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
    |> filter_chunks(opts)
    |> order_by([chunk], asc: chunk.source_type, asc: chunk.source_id, asc: chunk.chunk_key)
    |> preload(:catalog_product)
    |> Repo.all()
  end

  def get_chunk(%Scope{} = scope, id) do
    Chunk
    |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
    |> where([chunk], chunk.id == ^id)
    |> preload(:catalog_product)
    |> Repo.one()
  end

  def upsert_product_chunks(scope, product_or_id, opts \\ [])

  def upsert_product_chunks(%Scope{} = scope, %ProductDocument{} = product, opts) do
    with :ok <- ensure_product_tenant(scope, product) do
      if product.catalog_status == "active" do
        do_upsert_product_chunks(scope, product, opts)
      else
        with {:ok, deleted_count} <- mark_product_chunks_deleted(scope, product) do
          {:ok, %{chunks: [], deleted: deleted_count}}
        end
      end
    end
  end

  def upsert_product_chunks(%Scope{} = scope, product_id, opts) when is_integer(product_id) do
    case Catalog.get_product(scope, product_id) do
      %ProductDocument{} = product -> upsert_product_chunks(scope, product, opts)
      nil -> {:error, :not_found}
    end
  end

  def refresh_product_chunks(%Scope{} = scope, product_or_id, opts \\ []) do
    with {:ok, %{chunks: chunks} = upsert_result} <-
           upsert_product_chunks(scope, product_or_id, opts),
         {:ok, embedding_result} <- embed_pending_chunks(scope, chunks, opts) do
      {:ok, Map.merge(upsert_result, embedding_result)}
    end
  end

  def mark_product_chunks_deleted(%Scope{} = scope, %ProductDocument{} = product) do
    with :ok <- ensure_product_tenant(scope, product) do
      now = utc_now()

      {count, _result} =
        Chunk
        |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
        |> where([chunk], chunk.catalog_product_id == ^product.id)
        |> where([chunk], chunk.chunk_status != "deleted")
        |> Repo.update_all(
          set: [
            chunk_status: "deleted",
            embedding_status: "skipped",
            updated_at: now
          ]
        )

      {:ok, count}
    end
  end

  def store_chunk_embedding(%Scope{} = scope, %Chunk{} = chunk, attrs) do
    with :ok <- ensure_chunk_tenant(scope, chunk) do
      chunk
      |> Chunk.embedding_changeset(attrs)
      |> Repo.update()
    end
  end

  def cache_version(%Scope{} = scope) do
    cache_version_for_tenant_ids([scope.tenant_id])
  end

  def cache_version(%RetrievalScope{allowed_tenant_ids: []}), do: "0:none"

  def cache_version(%RetrievalScope{allowed_tenant_ids: tenant_ids}) do
    cache_version_for_tenant_ids(tenant_ids)
  end

  defp cache_version_for_tenant_ids(tenant_ids) do
    {count, updated_at} =
      Chunk
      |> where([chunk], chunk.tenant_id in ^tenant_ids)
      |> where([chunk], chunk.chunk_status == "active")
      |> select([chunk], {count(chunk.id), max(chunk.updated_at)})
      |> Repo.one()

    "#{count}:#{timestamp_version(updated_at)}"
  end

  defp do_upsert_product_chunks(%Scope{} = scope, %ProductDocument{} = product, opts) do
    Repo.transaction(fn ->
      attrs_list = CatalogProduct.build(product)

      chunks =
        attrs_list
        |> Enum.reduce_while([], fn attrs, acc ->
          case upsert_chunk(attrs, opts) do
            {:ok, %Chunk{} = chunk} -> {:cont, [chunk | acc]}
            {:error, reason} -> Repo.rollback(reason)
          end
        end)
        |> Enum.reverse()

      mark_missing_product_chunks_deleted!(scope, product, Enum.map(attrs_list, & &1.chunk_key))
      chunks
    end)
    |> case do
      {:ok, chunks} -> {:ok, %{chunks: chunks, deleted: 0}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp upsert_chunk(attrs, opts) do
    current_model = Embeddings.embedding_model(opts)
    current_dimensions = Embeddings.embedding_dimensions(opts)

    attrs =
      Map.merge(attrs, %{
        embedding_model: current_model,
        embedding_dimensions: current_dimensions
      })

    case get_existing_chunk(attrs) do
      nil ->
        attrs
        |> pending_embedding_attrs()
        |> then(&Chunk.changeset(%Chunk{}, &1))
        |> Repo.insert()

      %Chunk{} = chunk ->
        attrs =
          if embedding_current?(chunk, attrs.content_hash, current_model, current_dimensions) do
            preserve_embedding_attrs(attrs, chunk)
          else
            pending_embedding_attrs(attrs)
          end

        chunk
        |> Chunk.changeset(attrs)
        |> Repo.update()
    end
  end

  defp get_existing_chunk(attrs) do
    Repo.get_by(Chunk,
      tenant_id: attrs.tenant_id,
      source_type: attrs.source_type,
      source_id: attrs.source_id,
      chunk_key: attrs.chunk_key
    )
  end

  defp embed_pending_chunks(%Scope{} = scope, chunks, opts) do
    pending_chunks = Enum.filter(chunks, &(&1.embedding_status == "pending"))

    if pending_chunks == [] do
      {:ok, %{embedded: 0, failed: 0, skipped: length(chunks)}}
    else
      texts = Enum.map(pending_chunks, & &1.content)

      case Embeddings.embed_texts(scope, texts, opts) do
        {:ok, response} ->
          pending_chunks
          |> Enum.zip(response.vectors)
          |> Enum.reduce_while({:ok, 0}, fn {chunk, vector}, {:ok, count} ->
            case store_ready(scope, chunk, vector, response) do
              {:ok, _chunk} -> {:cont, {:ok, count + 1}}
              {:error, reason} -> {:halt, {:error, reason}}
            end
          end)
          |> case do
            {:ok, embedded_count} ->
              {:ok,
               %{embedded: embedded_count, failed: 0, skipped: length(chunks) - embedded_count}}

            {:error, reason} ->
              {:error, reason}
          end

        {:error, %Error{} = error} ->
          Enum.each(pending_chunks, &mark_failed(scope, &1, error))
          {:error, error}
      end
    end
  end

  defp store_ready(%Scope{} = scope, %Chunk{} = chunk, vector, response) do
    dimensions = length(vector)

    if dimensions == response.dimensions do
      store_chunk_embedding(scope, chunk, %{
        embedding: Pgvector.new(vector),
        embedding_status: "ready",
        embedding_model: response.model,
        embedding_dimensions: dimensions,
        embedded_at: utc_now(),
        embedding_error: nil
      })
    else
      mark_failed(scope, chunk, Error.invalid_response("Embedding dimensions do not match"))
    end
  end

  defp mark_failed(%Scope{} = scope, %Chunk{} = chunk, %Error{} = error) do
    store_chunk_embedding(scope, chunk, %{
      embedding_status: "failed",
      embedding_error: Error.sanitize_message(error.message)
    })
  end

  defp mark_missing_product_chunks_deleted!(%Scope{} = scope, %ProductDocument{} = product, keys) do
    now = utc_now()

    query =
      Chunk
      |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
      |> where([chunk], chunk.catalog_product_id == ^product.id)
      |> where([chunk], chunk.chunk_status != "deleted")

    query =
      case keys do
        [] -> query
        keys -> where(query, [chunk], chunk.chunk_key not in ^keys)
      end

    Repo.update_all(query,
      set: [
        chunk_status: "deleted",
        embedding_status: "skipped",
        updated_at: now
      ]
    )
  end

  defp pending_embedding_attrs(attrs) do
    Map.merge(attrs, %{
      embedding: nil,
      embedding_status: "pending",
      embedded_at: nil,
      embedding_error: nil
    })
  end

  defp preserve_embedding_attrs(attrs, %Chunk{} = chunk) do
    Map.merge(attrs, %{
      embedding: chunk.embedding,
      embedding_status: chunk.embedding_status,
      embedding_model: chunk.embedding_model,
      embedding_dimensions: chunk.embedding_dimensions,
      embedded_at: chunk.embedded_at,
      embedding_error: chunk.embedding_error
    })
  end

  defp embedding_current?(%Chunk{} = chunk, content_hash, model, dimensions) do
    chunk.chunk_status == "active" and chunk.embedding_status == "ready" and
      chunk.content_hash == content_hash and chunk.embedding_model == model and
      chunk.embedding_dimensions == dimensions
  end

  defp filter_chunks(query, opts) do
    Enum.reduce(opts, query, fn
      {:catalog_product_id, product_id}, query ->
        where(query, [chunk], chunk.catalog_product_id == ^product_id)

      {:source_type, source_type}, query ->
        where(query, [chunk], chunk.source_type == ^source_type)

      {:source_id, source_id}, query ->
        where(query, [chunk], chunk.source_id == ^source_id)

      {:chunk_status, status}, query ->
        where(query, [chunk], chunk.chunk_status == ^status)

      {:embedding_status, status}, query ->
        where(query, [chunk], chunk.embedding_status == ^status)

      {_key, _value}, query ->
        query
    end)
  end

  defp ensure_product_tenant(%Scope{} = scope, %ProductDocument{} = product) do
    if product.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_chunk_tenant(%Scope{} = scope, %Chunk{} = chunk) do
    if chunk.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp timestamp_version(nil), do: 0
  defp timestamp_version(%DateTime{} = datetime), do: DateTime.to_unix(datetime)

  defp timestamp_version(%NaiveDateTime{} = datetime) do
    datetime
    |> DateTime.from_naive!("Etc/UTC")
    |> DateTime.to_unix()
  end

  defp utc_now, do: DateTime.utc_now(:second)
end
