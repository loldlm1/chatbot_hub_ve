defmodule AgenticAssistantPlatformVe.Integrations.Workers.EventWorker do
  use Oban.Worker, queue: :catalog, max_attempts: 3

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.Workers.ProductSyncWorker
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Ecommerce.Error, as: EcommerceError
  alias AgenticAssistantPlatformVe.Integrations
  alias AgenticAssistantPlatformVe.Integrations.Event
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"tenant_id" => tenant_id, "integration_event_id" => integration_event_id}
      }) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    with %Event{} = event <- Integrations.get_event(scope, integration_event_id),
         :ok <- ensure_processable(event),
         {:ok, event} <- Integrations.mark_processing(scope, event),
         {:ok, setting} <- fetch_connection(scope, event) do
      process_event(scope, event, setting)
    else
      nil -> {:cancel, "Integration event not found"}
      {:skip, _status} -> :ok
      {:error, :connection_not_found} -> {:cancel, "Connection setting not found"}
      {:error, :connection_inactive} -> {:cancel, "Connection setting inactive"}
      {:error, reason} -> {:error, safe_error(reason)}
    end
  end

  def enqueue(tenant_id, integration_event_id, opts \\ []) do
    %{"tenant_id" => tenant_id, "integration_event_id" => integration_event_id}
    |> new(unique: [period: Keyword.get(opts, :unique_period, 60)])
    |> Oban.insert()
  end

  defp process_event(
         %Scope{} = scope,
         %Event{event_type: "catalog.sync_request"} = event,
         setting
       ) do
    case ProductSyncWorker.enqueue(scope.tenant_id, setting.id) do
      {:ok, _job} ->
        mark_processed(scope, event, %{worker: "catalog_product_sync"})

      {:error, reason} ->
        mark_failed(scope, event, reason)
    end
  end

  defp process_event(
         %Scope{} = scope,
         %Event{event_type: "catalog.product_updated"} = event,
         %ConnectionSetting{} = setting
       ) do
    with {:ok, token} <- Ecommerce.resolve_connection_token(scope, setting) do
      case Catalog.sync_product(scope, setting, token, event.external_id) do
        {:ok, {action, _product}} ->
          mark_processed(scope, event, %{catalog_action: Atom.to_string(action)})

        {:error, %EcommerceError{type: :not_found}} ->
          soft_delete_and_ignore(scope, event, setting, "source_product_not_found")

        {:error, reason} ->
          mark_failed(scope, event, reason)
      end
    else
      {:error, reason} -> mark_failed(scope, event, reason)
    end
  end

  defp process_event(
         %Scope{} = scope,
         %Event{event_type: "catalog.product_deleted"} = event,
         %ConnectionSetting{} = setting
       ) do
    case Catalog.soft_delete_product(scope, setting, event.external_id) do
      {:ok, {:deleted, _product}} ->
        mark_processed(scope, event, %{catalog_action: "deleted"})

      {:ok, :not_found} ->
        mark_ignored(scope, event, :local_product_not_found, %{catalog_action: "not_found"})

      {:error, reason} ->
        mark_failed(scope, event, reason)
    end
  end

  defp fetch_connection(%Scope{} = scope, %Event{} = event) do
    case Ecommerce.get_active_connection_setting(scope, event.connection_setting_id) do
      %ConnectionSetting{} = setting -> {:ok, setting}
      nil -> {:error, :connection_not_found}
    end
  end

  defp soft_delete_and_ignore(%Scope{} = scope, %Event{} = event, setting, reason) do
    case Catalog.soft_delete_product(scope, setting, event.external_id, source_status: "missing") do
      {:ok, _result} ->
        mark_ignored(scope, event, reason, %{catalog_action: "soft_deleted"})

      {:error, delete_reason} ->
        mark_failed(scope, event, delete_reason)
    end
  end

  defp mark_processed(%Scope{} = scope, %Event{} = event, metadata) do
    case Integrations.mark_processed(scope, event, metadata) do
      {:ok, _event} -> :ok
      {:error, reason} -> {:error, safe_error(reason)}
    end
  end

  defp mark_ignored(%Scope{} = scope, %Event{} = event, reason, metadata) do
    case Integrations.mark_ignored(scope, event, reason, metadata) do
      {:ok, _event} -> :ok
      {:error, reason} -> {:error, safe_error(reason)}
    end
  end

  defp mark_failed(%Scope{} = scope, %Event{} = event, reason) do
    Integrations.mark_failed(scope, event, reason)

    if retryable?(reason) do
      {:error, safe_error(reason)}
    else
      {:cancel, safe_error(reason)}
    end
  end

  defp ensure_processable(%Event{status: status}) when status in ["processed", "ignored"],
    do: {:skip, status}

  defp ensure_processable(%Event{}), do: :ok

  defp retryable?(%EcommerceError{type: type})
       when type in [:timeout, :transport_failure, :bad_status],
       do: true

  defp retryable?(:missing_credential), do: false
  defp retryable?(:connection_not_found), do: false
  defp retryable?(:connection_inactive), do: false
  defp retryable?(%Ecto.Changeset{}), do: false
  defp retryable?(_reason), do: true

  defp safe_error(%EcommerceError{} = error), do: error.message
  defp safe_error(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error(reason) when is_binary(reason), do: String.slice(reason, 0, 500)
  defp safe_error(%Ecto.Changeset{}), do: "invalid_changeset"
  defp safe_error(reason), do: reason |> inspect() |> String.slice(0, 500)
end
