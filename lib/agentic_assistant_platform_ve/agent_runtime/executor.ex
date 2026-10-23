defmodule AgenticAssistantPlatformVe.AgentRuntime.Executor do
  @moduledoc "Server-owned executor seam; the worker maintains its lease while it runs."
  @callback run(AgenticAssistantPlatformVe.AgentRuntime.Lease.t()) ::
              {:ok, String.t()} | :paused | {:error, atom()}
end
