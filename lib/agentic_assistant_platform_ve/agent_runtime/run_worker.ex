defmodule AgenticAssistantPlatformVe.AgentRuntime.RunWorker do
  @moduledoc false
  use Oban.Worker, queue: :agents, max_attempts: 1
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Limits, Run, Scope}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"run_id" => id}}) do
    case Repo.get(Run, id, log: false) do
      nil ->
        :ok

      run ->
        case Admission.claim(Scope.of(run), run.id) do
          {:ok, lease} ->
            execute(lease, run.purpose)

          {:error, :capacity_unavailable} ->
            {:snooze, 1}

          {:error, :turn_cancelled} ->
            AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.settle_cancellation(run.id)

          {:error, reason}
          when reason in [
                 :scope_unavailable,
                 :admin_authorization_required,
                 :knowledge_scope_changed,
                 :memory_binding_unavailable,
                 :memory_sources_unavailable
               ] ->
            AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.settle_unavailable(
              Scope.of(run),
              run.id,
              run.fence
            )

          {:error, _reason} ->
            :ok
        end
    end
  end

  defp execute(lease, purpose) do
    executor =
      case purpose do
        "proof" ->
          AgenticAssistantPlatformVe.AgentRuntime.Inference.ProofRunner

        "memory" ->
          AgenticAssistantPlatformVe.AgentRuntime.MemoryRunner

        _ ->
          Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])[:executor] ||
            AgenticAssistantPlatformVe.AgentRuntime.Runner
      end

    if is_atom(executor) and not is_nil(executor) and Code.ensure_loaded?(executor) and
         function_exported?(executor, :run, 1) do
      previous = Process.flag(:trap_exit, true)
      task = Task.async(fn -> invoke(executor, lease) end)

      try do
        await(task, lease)
      after
        Task.shutdown(task, :brutal_kill)
        Process.flag(:trap_exit, previous)
      end
    else
      finish(lease, "unavailable")
    end
  end

  defp await(task, lease) do
    case Task.yield(task, Limits.get(:heartbeat_ms)) do
      {:ok, {:ok, status}} when status in ["completed", "unavailable"] ->
        finish(lease, status)

      {:ok, :paused} ->
        case AgentRuntime.verify_paused(lease) do
          {:ok, _} -> :ok
          {:error, _} -> invalid_transition(lease)
        end

      {:ok, _} ->
        finish(lease, "failed")

      {:exit, _reason} ->
        finish(lease, "failed")

      nil ->
        case Admission.heartbeat(lease) do
          {:ok, _} ->
            await(task, lease)

          {:error, :turn_cancelled} ->
            AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.settle_cancellation(
              lease.run_id
            )

          {:error, reason}
          when reason in [
                 :scope_unavailable,
                 :admin_authorization_required,
                 :knowledge_scope_changed,
                 :memory_binding_unavailable,
                 :memory_sources_unavailable
               ] ->
            AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.settle_unavailable(
              lease.scope,
              lease.run_id,
              lease.fence
            )

          {:error, _} ->
            :ok
        end
    end
  end

  defp finish(lease, status) do
    case AgentRuntime.finish(lease, status) do
      {:ok, _} ->
        :ok

      {:error, :children_active} ->
        invalid_transition(lease)

      {:error, :stale_execution} ->
        :ok

      {:error, :turn_cancelled} ->
        AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.settle_cancellation(lease.run_id)

      {:error, reason}
      when reason in [
             :scope_unavailable,
             :admin_authorization_required,
             :knowledge_scope_changed,
             :memory_binding_unavailable,
             :memory_sources_unavailable
           ] ->
        AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.settle_unavailable(
          lease.scope,
          lease.run_id,
          lease.fence
        )

      {:error, _} ->
        {:error, :transition_unavailable}
    end
  end

  defp invalid_transition(lease) do
    case AgentRuntime.finish(lease, "failed") do
      {:ok, _} -> {:error, :invalid_executor_transition}
      {:error, _} -> {:error, :transition_unavailable}
    end
  end

  defp invoke(executor, lease) do
    executor.run(lease)
  rescue
    _exception -> {:error, :execution_failed}
  catch
    _kind, _reason -> {:error, :execution_failed}
  end
end
