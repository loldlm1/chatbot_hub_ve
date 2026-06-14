defmodule ChatbotHubVe.RAG do
  alias ChatbotHubVe.Assistants.RuntimeScope
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.RAG.Chunks
  alias ChatbotHubVe.RAG.Embeddings.ProductEmbeddings
  alias ChatbotHubVe.RAG.Grounding
  alias ChatbotHubVe.RAG.Retriever
  alias ChatbotHubVe.Tenants.Scope

  def retrieve_products(scope, text, opts \\ [])

  def retrieve_products(%Scope{} = scope, text, opts),
    do: Retriever.retrieve_products(scope, text, opts)

  def retrieve_products(%RuntimeScope{} = scope, text, opts),
    do: Retriever.retrieve_products(scope, text, opts)

  def build_grounding(scope, session, message, opts \\ [])

  def build_grounding(%Scope{} = scope, %Session{} = session, %Message{} = message, opts),
    do: Grounding.build(scope, session, message, opts)

  def build_grounding(%RuntimeScope{} = scope, %Session{} = session, %Message{} = message, opts),
    do: Grounding.build(scope, session, message, opts)

  def refresh_product_embedding(%Scope{} = scope, product_or_id, opts \\ []),
    do: ProductEmbeddings.refresh_product_embedding(scope, product_or_id, opts)

  def refresh_product_chunks(%Scope{} = scope, product_or_id, opts \\ []),
    do: Chunks.refresh_product_chunks(scope, product_or_id, opts)
end
