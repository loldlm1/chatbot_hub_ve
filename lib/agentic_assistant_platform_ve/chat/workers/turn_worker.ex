defmodule AgenticAssistantPlatformVe.Chat.Workers.TurnWorker do
  @moduledoc "Executes one queued generation; interrupted sends are never replayed automatically."
  use Oban.Worker, queue: :chat, max_attempts: 1
  alias AgenticAssistantPlatformVe.{Chat, Tenants}

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{
          "tenant_id" => tenant_id,
          "chat_turn_id" => turn_id,
          "expected_generation" => generation,
          "retry_count" => retry_count
        }
      }) do
    case Tenants.get_tenant(tenant_id) do
      nil ->
        {:cancel, "not_found"}

      tenant ->
        scope = Tenants.scope_for_tenant(tenant)

        case Chat.run_turn(scope, turn_id,
               expected_generation: generation,
               expected_retry_count: retry_count
             ) do
          {:error, :turn_pending} ->
            {:snooze, 1}

          {:error, :live_acceptance_required} ->
            case Chat.get_turn(scope, turn_id) do
              %{status: status} when status in ["queued", "running"] -> {:snooze, 1}
              _ -> :ok
            end

          _ ->
            :ok
        end
    end
  end

  def perform(_), do: {:cancel, "invalid_job"}

  def enqueue(tenant_id, turn_id, expected_generation, retry_count) do
    %{
      tenant_id: tenant_id,
      chat_turn_id: turn_id,
      expected_generation: expected_generation,
      retry_count: retry_count
    }
    |> new(
      unique: [
        period: 300,
        keys: [:chat_turn_id, :expected_generation, :retry_count],
        states: [:available, :scheduled, :executing]
      ]
    )
    |> Oban.insert()
  end
end
