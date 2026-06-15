defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Provider do
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Error
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Request
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Response

  @callback embed(Request.t(), keyword()) :: {:ok, Response.t()} | {:error, Error.t()}
end
