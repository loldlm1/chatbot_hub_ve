defmodule AgenticAssistantPlatformVe.Chat.Workers.RecoveryWorker do
  @moduledoc "Bounded periodic settlement independent of the inference queue."
  use Oban.Worker, queue: :usage, max_attempts: 3
  alias AgenticAssistantPlatformVe.Chat.Recovery
  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"tenant_id" => id}})
      when not is_integer(id) or id <= 0, do: {:cancel, "invalid_scope"}

  def perform(%Oban.Job{args: args}) do
    opts = if Map.has_key?(args, "tenant_id"), do: [tenant_id: args["tenant_id"]], else: []
    {:ok, _} = Recovery.run(opts)
    :ok
  end
end
