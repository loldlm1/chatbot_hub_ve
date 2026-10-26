defmodule AgenticAssistantPlatformVeWeb.StreamLease do
  @moduledoc "Independent subscriber expiry; never owns or cancels durable inference."

  def start(owner, opts \\ []) when is_pid(owner) do
    supervisor = Keyword.get(opts, :supervisor, AgenticAssistantPlatformVe.Chat.StreamSupervisor)
    lifetime = Keyword.get(opts, :lifetime_ms, 30_000)

    if is_integer(lifetime) and lifetime in 1..30_000 do
      Task.Supervisor.start_child(supervisor, fn ->
        ref = Process.monitor(owner)

        receive do
          {:DOWN, ^ref, :process, ^owner, _} -> :ok
        after
          lifetime -> Process.exit(owner, :kill)
        end
      end)
    else
      {:error, :invalid_deadline}
    end
  end

  def stop(pid) when is_pid(pid) do
    Process.exit(pid, :shutdown)
    :ok
  end
end
