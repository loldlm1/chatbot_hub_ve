defmodule AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker do
  @moduledoc "Generation-bound deadline settlement; an old watchdog cannot fail a retry."
  use Oban.Worker, queue: :chat, max_attempts: 1
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Chat, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Chat.{Turn, TurnLifecycle}

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{
          "tenant_id" => tenant_id,
          "chat_turn_id" => turn_id,
          "attempt_generation" => generation
        }
      }) do
    with tenant when not is_nil(tenant) <- Tenants.get_tenant(tenant_id),
         scope = Tenants.scope_for_tenant(tenant),
         %Turn{status: "running", attempt_generation: ^generation} = turn <-
           Repo.one(from(t in Turn, where: t.id == ^turn_id and t.tenant_id == ^scope.tenant_id),
             log: false,
             telemetry_event: nil,
             timeout: 3_000
           ) do
      if TurnLifecycle.deadline_due?(turn.deadline_at) do
        case TurnLifecycle.fail(scope, turn, :deadline_exceeded) do
          {:ok, failed} -> Chat.cancel_active(failed)
          _ -> :ok
        end

        :ok
      else
        {:snooze, max(DateTime.diff(turn.deadline_at, DateTime.utc_now(:second)), 1)}
      end
    else
      _ -> :ok
    end
  end

  def perform(_), do: {:cancel, "invalid_job"}

  def enqueue(tenant_id, turn_id, generation, deadline_at) do
    %{tenant_id: tenant_id, chat_turn_id: turn_id, attempt_generation: generation}
    |> new(
      scheduled_at: deadline_at,
      unique: [
        period: 300,
        keys: [:chat_turn_id, :attempt_generation],
        states: [:available, :scheduled, :executing]
      ]
    )
    |> Oban.insert()
  end
end
