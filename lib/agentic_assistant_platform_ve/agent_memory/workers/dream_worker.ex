defmodule AgenticAssistantPlatformVe.AgentMemory.Workers.DreamWorker do
  @moduledoc """
  Delayed AgentMemory dream consolidation worker.
  """

  use Oban.Worker,
    queue: :agent_memory,
    max_attempts: 3,
    replace: [scheduled: [:scheduled_at], available: [:scheduled_at]]

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Dreamer
  alias AgenticAssistantPlatformVe.Tenants

  @job_kind "agent_memory_dream"
  @default_delay_seconds 60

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
        consolidate(scope, memory_session)
    end
  end

  def perform(%Oban.Job{}), do: {:cancel, "AgentMemory dream args missing"}

  def enqueue(tenant_id, memory_session_id, opts \\ [])
      when is_integer(tenant_id) and is_integer(memory_session_id) do
    if enabled?() do
      cancel_pending(tenant_id, memory_session_id)

      %{
        "tenant_id" => tenant_id,
        "agent_memory_session_id" => memory_session_id,
        "job_kind" => @job_kind
      }
      |> new(
        schedule_in: delay_seconds(opts),
        unique: [
          period: 300,
          keys: [:agent_memory_session_id, :job_kind],
          states: [:available, :scheduled, :executing]
        ]
      )
      |> Oban.insert()
    else
      {:ok, :disabled}
    end
  end

  def cancel_pending(tenant_id, memory_session_id)
      when is_integer(tenant_id) and is_integer(memory_session_id) do
    args = %{
      "tenant_id" => tenant_id,
      "agent_memory_session_id" => memory_session_id,
      "job_kind" => @job_kind
    }

    Oban.Job
    |> where([job], job.worker == ^inspect(__MODULE__))
    |> where([job], job.state in ["available", "scheduled", "retryable"])
    |> where([job], fragment("? @> ?", job.args, ^args))
    |> Oban.cancel_all_jobs()
  end

  defp consolidate(scope, memory_session) do
    case Dreamer.consolidate(scope, memory_session) do
      {:ok, _result} -> :ok
      {:skip, :no_accepted_observations} -> :ok
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  defp enabled? do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:dream, [])
    |> Keyword.get(:enabled, true)
  end

  defp delay_seconds(opts) do
    opts
    |> Keyword.get(:delay_seconds)
    |> positive_integer(config_value(:delay_seconds, @default_delay_seconds))
  end

  defp config_value(key, default) do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:dream, [])
    |> Keyword.get(key, default)
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default
end
