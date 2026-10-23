defmodule AgenticAssistantPlatformVe.RateLimitPruneWorker do
  @moduledoc "Deletes expired shared abuse counters in bounded lock-skipping batches."
  use Oban.Worker,
    queue: :usage,
    max_attempts: 1,
    unique: [period: 60, states: [:available, :scheduled, :executing]]

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Enum.reduce_while(1..16, :ok, fn _, :ok ->
      case AgenticAssistantPlatformVe.RateLimit.prune() do
        {:ok, 1000} -> {:cont, :ok}
        {:ok, _} -> {:halt, :ok}
      end
    end)
  end
end
