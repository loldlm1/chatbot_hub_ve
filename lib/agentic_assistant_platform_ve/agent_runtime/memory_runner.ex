defmodule AgenticAssistantPlatformVe.AgentRuntime.MemoryRunner do
  @moduledoc "One durable root and budget for candidate derivation and accepted-memory validation."
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Executor
  alias AgenticAssistantPlatformVe.AgentMemory.{Acceptance, Deriver}
  alias AgenticAssistantPlatformVe.AgentRuntime.MemoryExecution

  @impl true
  def run(lease), do: run(lease, [])
  @doc false
  def run(lease, opts) do
    with {:ok, current} <- MemoryExecution.context(lease) do
      if current.cycle.phase == "completed" do
        {:ok, "completed"}
      else
        native_opts =
          Keyword.merge(
            MemoryExecution.projection_opts(),
            Keyword.merge(Keyword.take(opts, [:client]),
              lease: lease,
              frozen_events: current.events
            )
          )

        with {:ok, attempt} <- Deriver.derive(current.scope, current.memory_session, native_opts),
             {:ok, _} <-
               Acceptance.accept_derivation_attempt(
                 current.scope,
                 current.memory_session,
                 attempt,
                 native_opts
               ) do
          {:ok, "completed"}
        else
          _ -> {:ok, "unavailable"}
        end
      end
    else
      _ -> {:ok, "unavailable"}
    end
  rescue
    _ -> {:ok, "unavailable"}
  catch
    _, _ -> {:ok, "unavailable"}
  end
end
