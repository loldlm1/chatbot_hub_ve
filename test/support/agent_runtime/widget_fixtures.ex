defmodule AgenticAssistantPlatformVe.AgentRuntime.WidgetFixtures do
  @moduledoc false
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, AgentRuntime}
  alias AgenticAssistantPlatformVe.AgentRuntime.{MemoryFixtures, Run, Runner, RunWorker}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Router, Settlement}

  def enable do
    MemoryFixtures.configure(:agent_runtime, enabled: true, executor: __MODULE__.Executor)
  end

  def start_worker(scope), do: start_owned_worker({:tenant, scope.tenant_id})

  def start_owned_worker(owner) do
    MemoryFixtures.connect_owner(owner)
    {:ok, pid} = Task.start(fn -> loop(owner) end)

    ExUnit.Callbacks.on_exit(fn ->
      ref = Process.monitor(pid)
      send(pid, :stop)

      receive do
        {:DOWN, ^ref, :process, ^pid, _} -> :ok
      after
        5_000 -> Process.exit(pid, :kill)
      end
    end)

    :ok
  end

  defp loop(owner) do
    runs = AgenticAssistantPlatformVe.AgentRuntime.Scope.owned_query(Run, owner)

    for id <-
          Repo.all(
            from(r in runs,
              where: r.purpose == "chat" and r.status == "queued",
              select: r.id
            ),
            log: false
          ) do
      RunWorker.perform(%Oban.Job{args: %{"run_id" => id}})
    end

    receive do
      :stop -> :ok
    after
      20 -> loop(owner)
    end
  end

  defmodule Executor do
    def run(lease), do: Runner.run(lease, client: AgentRuntime.WidgetFixtures.Client)
  end

  defmodule Client do
    def stream(_, _, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)
      {:ok, _} = Router.start(permit, Keyword.fetch!(opts, :lease), "SYNTHETIC-WIDGET-REQUEST")

      body =
        Jason.encode!(%{
          answer_text: "Hola, puedo ayudarte.",
          card_mode: "none",
          selected_citation_keys: []
        })

      events = [
        ReqLLM.StreamEvent.new(:text_delta, body),
        ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
          provider_meta: %{"status" => "completed"}
        })
      ]

      {:ok, events, fn outcome -> Settlement.close(permit, outcome) end}
    end
  end
end
