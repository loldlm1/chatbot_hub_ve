defmodule AgenticAssistantPlatformVe.Workers.PruneAgentTraceContentWorker do
  @moduledoc "Hourly bounded agent-body cleanup; content-free effect and financial ledgers remain."
  use Oban.Worker, queue: :runtime_maintenance, max_attempts: 3, unique: [period: 300]
  alias AgenticAssistantPlatformVe.AgentRuntime.Retention

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    opts = if is_integer(args["tenant_id"]), do: [tenant_id: args["tenant_id"]], else: []
    with {:ok, _} <- Retention.prune(opts), do: :ok
  end
end
