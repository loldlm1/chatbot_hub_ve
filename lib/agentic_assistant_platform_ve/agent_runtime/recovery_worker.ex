defmodule AgenticAssistantPlatformVe.AgentRuntime.RecoveryWorker do
  @moduledoc "Reclaims expired execution with a fresh fence; never retries unknown external effects."
  use Oban.Worker,
    queue: :runtime_maintenance,
    max_attempts: 1,
    unique: [period: 10, states: [:available, :scheduled, :executing]]

  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Limits, Run, Scope}

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    case sweep() do
      {:ok, _count} -> :ok
      {:error, _reason} -> {:error, :recovery_unavailable}
    end
  end

  def sweep do
    selection =
      Admission.transaction(fn now ->
        AgenticAssistantPlatformVe.AgentRuntime.Inference.Settlement.reap!(now)
        disabled = not Limits.enabled?()

        runs =
          Repo.all(
            from(r in Run,
              where:
                (^disabled and r.status in ["queued", "running", "awaiting_approval"]) or
                  (r.status == "running" and r.lease_until <= ^now) or
                  (r.status == "queued" and r.queued_until <= ^now) or
                  (r.status == "awaiting_approval" and r.approval_until <= ^now),
              order_by: [asc: r.inserted_at],
              limit: ^Limits.get(:recovery_limit)
            ),
            log: false
          )

        Enum.map(runs, & &1.id)
      end)

    with {:ok, ids} <- selection do
      count =
        Enum.count(ids, fn id ->
          result =
            Admission.transaction(fn now ->
              run = Repo.get!(Run, id, log: false)

              cond do
                AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.cancellation_pending?(run) ->
                  AgentRuntime.cancel_tree!(run, "cancelled")

                not Limits.enabled?() and run.status in ["queued", "running", "awaiting_approval"] ->
                  AgentRuntime.cancel_tree!(run, "cancelled")

                run.status == "running" and DateTime.compare(run.lease_until, now) != :gt ->
                  Admission.recover!(Scope.of(run), run.id, now)

                run.status == "queued" and DateTime.compare(run.queued_until, now) != :gt ->
                  AgentRuntime.cancel_tree!(run, "expired")

                run.status == "awaiting_approval" and
                    DateTime.compare(run.approval_until, now) != :gt ->
                  AgentRuntime.cancel_tree!(run, "expired")

                true ->
                  Repo.rollback(:run_owned)
              end
            end)

          case result do
            {:ok, _} ->
              Run
              |> Repo.get(id, log: false)
              |> AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.notify_terminal()

              true

            {:error, :scope_unavailable} ->
              match?(
                {:ok, _},
                Admission.transaction(fn _ ->
                  run = Repo.get!(Run, id, log: false)
                  AgentRuntime.cancel_tree!(run, "cancelled")
                end)
              )

            {:error, reason}
            when reason in [
                   :admin_authorization_required,
                   :memory_binding_unavailable,
                   :memory_sources_unavailable
                 ] ->
              match?(
                {:ok, _},
                Admission.transaction(fn _ ->
                  run = Repo.get!(Run, id, log: false)
                  AgentRuntime.cancel_tree!(run, "unavailable")
                end)
              )

            {:error, _} ->
              false
          end
        end)

      {:ok, count}
    end
  end
end
