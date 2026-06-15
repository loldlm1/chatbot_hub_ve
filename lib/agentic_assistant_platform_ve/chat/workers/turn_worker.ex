defmodule AgenticAssistantPlatformVe.Chat.Workers.TurnWorker do
  use Oban.Worker, queue: :chat, max_attempts: 1

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Tenants

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "chat_turn_id" => turn_id}}) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case Chat.get_turn(scope, turn_id) do
      nil ->
        {:cancel, "Chat turn not found"}

      turn ->
        case Chat.run_widget_turn(scope, turn) do
          {:ok, _turn} -> :ok
          {:error, _reason} -> :ok
        end
    end
  end

  def enqueue(tenant_id, turn_id) do
    %{tenant_id: tenant_id, chat_turn_id: turn_id}
    |> new(
      unique: [period: 300, keys: [:chat_turn_id], states: [:available, :scheduled, :executing]]
    )
    |> Oban.insert()
  end
end
