defmodule AgenticAssistantPlatformVe.LLM.Provider do
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StreamEvent

  @callback complete(Request.t(), keyword()) :: {:ok, Response.t()} | {:error, Error.t()}
  @callback stream(Request.t(), keyword()) ::
              {:ok, Enumerable.t(StreamEvent.t())} | {:error, Error.t()}
end
