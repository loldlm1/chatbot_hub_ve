defmodule AgenticAssistantPlatformVe.Catalog.Workers.ProductSyncWorker do
  use Oban.Worker, queue: :catalog, max_attempts: 3

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.Error
  alias AgenticAssistantPlatformVe.Tenants

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"tenant_id" => tenant_id, "connection_setting_id" => connection_setting_id}
      }) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    with setting when not is_nil(setting) <-
           Ecommerce.get_connection_setting(scope, connection_setting_id),
         {:ok, token} <- Ecommerce.resolve_connection_token(scope, setting) do
      case Catalog.sync_products(scope, setting, token) do
        {:ok, _result} -> :ok
        {:error, %{reason: %Error{} = error}} -> handle_provider_error(error)
        {:error, %{reason: reason}} -> {:error, inspect(reason)}
        {:error, reason} -> {:error, inspect(reason)}
      end
    else
      nil -> {:cancel, "Connection setting not found"}
      {:error, reason} -> {:cancel, to_string(reason)}
    end
  end

  def enqueue(tenant_id, connection_setting_id, opts \\ []) do
    %{"tenant_id" => tenant_id, "connection_setting_id" => connection_setting_id}
    |> new(unique: [period: Keyword.get(opts, :unique_period, 60)])
    |> Oban.insert()
  end

  defp handle_provider_error(%Error{type: type} = error)
       when type in [:timeout, :transport_failure, :bad_status],
       do: {:error, error.message}

  defp handle_provider_error(%Error{} = error), do: {:cancel, error.message}
end
