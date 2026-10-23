defmodule AgenticAssistantPlatformVe.AgentRuntime.RecoveryScheduler do
  @moduledoc "Enqueues idempotent durable recovery sweeps; each database fence owns recovery."
  use GenServer
  alias AgenticAssistantPlatformVe.AgentRuntime.RecoveryWorker

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def enqueue, do: %{} |> RecoveryWorker.new() |> Oban.insert()

  @impl true
  def init(_opts) do
    if Oban.config().testing in [:manual, :inline] do
      :ignore
    else
      Process.send_after(self(), :sweep, 5_000)
      {:ok, nil}
    end
  end

  @impl true
  def handle_info(:sweep, state) do
    enqueue()
    Process.send_after(self(), :sweep, 5_000)
    {:noreply, state}
  end
end
