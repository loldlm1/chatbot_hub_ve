defmodule AgenticAssistantPlatformVe.AgentMemory.Workers.SummarizeSessionWorker do
  @moduledoc """
  Generates AgentMemory session summaries asynchronously.
  """

  use Oban.Worker, queue: :agent_memory, max_attempts: 3

  @job_kind "agent_memory_summarize_session"

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Summarizer
  alias AgenticAssistantPlatformVe.Tenants

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"tenant_id" => tenant_id, "agent_memory_session_id" => memory_session_id}
      })
      when is_integer(tenant_id) and is_integer(memory_session_id) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case AgentMemory.get_session(scope, memory_session_id) do
      nil ->
        {:cancel, "AgentMemory session not found"}

      memory_session ->
        summarize(scope, memory_session)
    end
  end

  def perform(%Oban.Job{}), do: {:cancel, "AgentMemory summary args missing"}

  def enqueue(tenant_id, memory_session_id)
      when is_integer(tenant_id) and is_integer(memory_session_id) do
    %{
      "tenant_id" => tenant_id,
      "agent_memory_session_id" => memory_session_id,
      "job_kind" => @job_kind
    }
    |> new(
      unique: [
        period: 300,
        keys: [:agent_memory_session_id, :job_kind],
        states: [:available, :scheduled, :executing, :completed]
      ]
    )
    |> Oban.insert()
  end

  defp summarize(scope, memory_session) do
    case Summarizer.summarize(scope, memory_session) do
      {:ok, _result} -> :ok
      {:error, :no_new_events} -> :ok
      {:error, reason} -> {:error, inspect(reason)}
    end
  end
end
