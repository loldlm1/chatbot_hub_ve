defmodule AgenticAssistantPlatformVe.AgentRuntime.CrashProvider do
  @moduledoc false
  alias AgenticAssistantPlatformVe.AgentRuntime.{CapacityProvider, Runner}

  # BeamWeaver/ChatModel use the normal synthetic streaming client. Capture its
  # already-admitted capability privately; the peer dies before a completion.
  def stream(model, context, opts) do
    result = CapacityProvider.stream(model, context, opts)

    {:ok, _} =
      Agent.start_link(fn -> {opts[:lease], opts[:dispatch_permit]} end, name: __MODULE__)

    result
  end

  defmodule Executor do
    @moduledoc false
    @behaviour AgenticAssistantPlatformVe.AgentRuntime.Executor
    @impl true
    def run(lease),
      do: Runner.run(lease, client: AgenticAssistantPlatformVe.AgentRuntime.CrashProvider)
  end

  def ready?, do: not is_nil(Process.whereis(__MODULE__))
  def snapshot, do: Agent.get(__MODULE__, & &1)
end
