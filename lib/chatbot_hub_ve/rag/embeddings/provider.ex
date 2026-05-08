defmodule ChatbotHubVe.RAG.Embeddings.Provider do
  alias ChatbotHubVe.RAG.Embeddings.Error
  alias ChatbotHubVe.RAG.Embeddings.Request
  alias ChatbotHubVe.RAG.Embeddings.Response

  @callback embed(Request.t(), keyword()) :: {:ok, Response.t()} | {:error, Error.t()}
end
