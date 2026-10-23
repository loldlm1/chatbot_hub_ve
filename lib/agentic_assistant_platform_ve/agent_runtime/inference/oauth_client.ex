defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthClient do
  @moduledoc "Server-only OAuth/catalog HTTP boundary. Errors never contain provider bodies."
  @callback exchange(map()) :: {:ok, map()} | {:error, atom()}
  @callback refresh(map()) :: {:ok, map()} | {:error, atom()}
  @callback jwks() :: {:ok, map()} | {:error, atom()}
  @callback models(map()) :: {:ok, list(map())} | {:error, atom()}
end
