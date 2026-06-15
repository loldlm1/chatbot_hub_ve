defmodule AgenticAssistantPlatformVe.Workers.OpenRouterRouteCleanupWorker do
  @moduledoc """
  Removes non-selectable OpenRouter route ids from tenant widget settings.
  """

  use Oban.Worker, queue: :default, max_attempts: 3

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Widget.Settings

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"route_id" => route_id}}) when is_binary(route_id) do
    route_id
    |> tenant_ids_for_route()
    |> Enum.reduce_while(:ok, fn tenant_id, :ok ->
      case cleanup_tenant(tenant_id, route_id) do
        {:ok, _result} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, inspect(reason)}}
      end
    end)
  end

  def perform(%Oban.Job{}), do: {:cancel, "OpenRouter route id missing"}

  def enqueue(route_id, opts \\ [])

  def enqueue(route_id, opts) when is_binary(route_id) do
    %{"route_id" => route_id}
    |> new(
      unique: [
        period: Keyword.get(opts, :unique_period, 300),
        keys: [:route_id],
        states: [:available, :scheduled, :executing]
      ]
    )
    |> Oban.insert()
  end

  def enqueue(_route_id, _opts), do: {:error, :invalid_route}

  defp tenant_ids_for_route(route_id) do
    Settings
    |> where([settings], fragment("? = ANY(?)", ^route_id, settings.live_llm_routes))
    |> select([settings], settings.tenant_id)
    |> Repo.all()
  end

  defp cleanup_tenant(tenant_id, route_id) do
    case Widget.cleanup_live_llm_routes(tenant_id, route_id) do
      {:ok, %Settings{} = settings} ->
        with {:ok, _event} <- record_cleanup_event(settings, route_id) do
          {:ok, settings}
        end

      {:ok, result} when result in [:unchanged, :not_found] ->
        {:ok, result}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp record_cleanup_event(%Settings{} = settings, route_id) do
    Audit.create_event(%{
      tenant_id: settings.tenant_id,
      action: "system.openrouter_route_cleanup",
      target_type: "widget_settings",
      target_id: to_string(settings.id),
      metadata: %{
        removed_route_id: route_id,
        ordered_route_count: length(settings.live_llm_routes || [])
      }
    })
  end
end
