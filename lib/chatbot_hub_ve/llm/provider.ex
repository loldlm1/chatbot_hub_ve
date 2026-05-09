defmodule ChatbotHubVe.LLM.Provider do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent

  @callback complete(Request.t(), keyword()) :: {:ok, Response.t()} | {:error, Error.t()}
  @callback stream(Request.t(), keyword()) ::
              {:ok, Enumerable.t(StreamEvent.t())} | {:error, Error.t()}
end
