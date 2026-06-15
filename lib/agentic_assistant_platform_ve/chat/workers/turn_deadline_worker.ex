defmodule AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker do
  @moduledoc """
  Fails chat turns that outlive the backend deadline before widget clients time out.
  """

  use Oban.Worker, queue: :chat, max_attempts: 1

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.TurnEvents
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.Tenants

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"tenant_id" => tenant_id, "chat_turn_id" => turn_id}
      }) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case Chat.get_turn(scope, turn_id) do
      %Turn{status: status, deadline_at: deadline_at} = turn
      when status in ["queued", "running"] ->
        if deadline_due?(deadline_at) do
          error =
            Error.timeout("Chat turn backend deadline exceeded", %{
              "failure_category" => "backend_turn_deadline",
              "timeout_layer" => "backend_watchdog",
              "deadline_at" => deadline_label(deadline_at)
            })

          with {:ok, failed_turn} <- TurnLifecycle.fail(scope, turn, error) do
            if failed_turn.status == "failed" do
              TurnEvents.broadcast(failed_turn, TurnEvents.failed_event(failed_turn))
            end

            :ok
          end
        else
          {:snooze, snooze_seconds(deadline_at)}
        end

      %Turn{} ->
        :ok

      nil ->
        {:cancel, "Chat turn not found"}
    end
  end

  @doc """
  Enqueues a deadline watchdog job for a running chat turn.
  """
  def enqueue(_tenant_id, _turn_id, nil), do: {:ok, nil}

  def enqueue(tenant_id, turn_id, %DateTime{} = deadline_at) do
    %{tenant_id: tenant_id, chat_turn_id: turn_id}
    |> new(
      scheduled_at: deadline_at,
      unique: [period: 300, keys: [:chat_turn_id], states: [:available, :scheduled, :executing]]
    )
    |> Oban.insert()
  end

  defp deadline_due?(%DateTime{} = deadline_at) do
    DateTime.compare(deadline_at, DateTime.utc_now(:second)) != :gt
  end

  defp deadline_due?(_deadline_at), do: true

  defp snooze_seconds(%DateTime{} = deadline_at) do
    max(DateTime.diff(deadline_at, DateTime.utc_now(:second), :second), 1)
  end

  defp snooze_seconds(_deadline_at), do: 1

  defp deadline_label(%DateTime{} = deadline_at), do: DateTime.to_iso8601(deadline_at)
  defp deadline_label(_deadline_at), do: nil
end
