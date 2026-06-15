defmodule AgenticAssistantPlatformVe.RAG.Embeddings.ProductEmbeddings do
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.RAG.Embeddings
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Error
  alias AgenticAssistantPlatformVe.RAG.Embeddings.ProductText
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def refresh_product_embedding(scope, product_or_id, opts \\ [])

  def refresh_product_embedding(%Scope{} = scope, %ProductDocument{} = product, opts) do
    with :ok <- ensure_product_tenant(scope, product),
         text <- ProductText.build(product),
         text_hash <- ProductText.hash(text),
         false <- embedding_current?(product, text_hash, opts),
         {:ok, _pending} <- mark_pending(scope, product, text_hash, opts),
         {:ok, response} <- Embeddings.embed_texts(scope, [text], opts),
         [vector] <- response.vectors do
      store_ready(scope, product, vector, response, text_hash)
    else
      true ->
        {:ok, {:skipped, product}}

      {:error, %Error{} = error} ->
        mark_failed(scope, product, error)

      {:error, reason} ->
        {:error, reason}
    end
  end

  def refresh_product_embedding(%Scope{} = scope, product_id, opts) when is_integer(product_id) do
    case Catalog.get_product(scope, product_id) do
      %ProductDocument{} = product -> refresh_product_embedding(scope, product, opts)
      nil -> {:error, :not_found}
    end
  end

  def mark_pending(%Scope{} = scope, %ProductDocument{} = product, text_hash, opts \\ []) do
    Catalog.store_product_embedding(scope, product, %{
      embedding_status: "pending",
      embedding_model: Embeddings.embedding_model(opts),
      embedding_dimensions: Embeddings.embedding_dimensions(opts),
      embedding_text_hash: text_hash,
      embedding_error: nil
    })
  end

  def store_ready(%Scope{} = scope, %ProductDocument{} = product, vector, response, text_hash) do
    dimensions = length(vector)

    if dimensions == response.dimensions do
      Catalog.store_product_embedding(scope, product, %{
        embedding: Pgvector.new(vector),
        embedding_status: "ready",
        embedding_model: response.model,
        embedding_dimensions: dimensions,
        embedding_text_hash: text_hash,
        embedded_at: utc_now(),
        embedding_error: nil
      })
    else
      mark_failed(scope, product, Error.invalid_response("Embedding dimensions do not match"))
    end
  end

  def mark_failed(%Scope{} = scope, %ProductDocument{} = product, %Error{} = error) do
    Catalog.store_product_embedding(scope, product, %{
      embedding_status: "failed",
      embedding_error: Error.sanitize_message(error.message)
    })
  end

  defp embedding_current?(%ProductDocument{} = product, text_hash, opts) do
    product.embedding_status == "ready" and product.embedding_text_hash == text_hash and
      product.embedding_dimensions == Embeddings.embedding_dimensions(opts) and
      product.embedding_model == Embeddings.embedding_model(opts)
  end

  defp ensure_product_tenant(%Scope{} = scope, %ProductDocument{} = product) do
    if product.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp utc_now, do: DateTime.utc_now(:second)
end
