defmodule AgenticAssistantPlatformVeWeb.Api.V1.Integrations.CatalogController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.Integrations
  alias AgenticAssistantPlatformVe.Integrations.Event
  alias AgenticAssistantPlatformVe.Integrations.Workers.EventWorker
  alias AgenticAssistantPlatformVeWeb.Api.V1.Integrations.ErrorHelpers

  def sync_request(conn, params), do: accept(conn, params, "catalog.sync_request")

  def product_updated(conn, params), do: accept(conn, params, "catalog.product_updated")

  def product_deleted(conn, params), do: accept(conn, params, "catalog.product_deleted")

  defp accept(conn, params, route_event_type) do
    with {:ok, idempotency_key} <- idempotency_key(conn),
         :ok <- ensure_event_type(params, route_event_type),
         attrs <- Map.put(params, "idempotency_key", idempotency_key),
         {:ok, %{event: %Event{} = event, duplicate?: duplicate?}} <-
           Integrations.accept_event(
             conn.assigns.tenant_scope,
             conn.assigns.integration_api_key,
             attrs
           ),
         {:ok, _job} <- maybe_enqueue(event, duplicate?) do
      conn
      |> put_status(:accepted)
      |> json(%{event: event_json(event, duplicate?)})
    else
      {:error, reason} ->
        handle_error(conn, reason)
    end
  end

  defp idempotency_key(conn) do
    case get_req_header(conn, "x-idempotency-key") do
      [value] when is_binary(value) ->
        value = String.trim(value)
        if value == "", do: {:error, :missing_idempotency_key}, else: {:ok, value}

      _other ->
        {:error, :missing_idempotency_key}
    end
  end

  defp ensure_event_type(params, route_event_type) do
    case Map.get(params, "event_type") do
      ^route_event_type -> :ok
      _other -> {:error, :invalid_event}
    end
  end

  defp maybe_enqueue(_event, true), do: {:ok, :duplicate}

  defp maybe_enqueue(%Event{} = event, false) do
    EventWorker.enqueue(event.tenant_id, event.id)
  end

  defp event_json(%Event{} = event, duplicate?) do
    %{
      id: event.public_id,
      event_type: event.event_type,
      status: event.status,
      duplicate: duplicate?,
      received_at: event.received_at
    }
  end

  defp handle_error(conn, :missing_idempotency_key) do
    ErrorHelpers.send_error(
      conn,
      400,
      "missing_idempotency_key",
      "X-Idempotency-Key header is required"
    )
  end

  defp handle_error(conn, :invalid_event) do
    ErrorHelpers.send_error(conn, 422, "invalid_event", "Event payload is invalid")
  end

  defp handle_error(conn, :missing_external_id) do
    ErrorHelpers.send_error(conn, 422, "missing_external_id", "Product external_id is required")
  end

  defp handle_error(conn, reason)
       when reason in [
              :missing_source,
              :unsupported_source,
              :missing_source_store_id,
              :connection_not_found,
              :ambiguous_connection
            ] do
    ErrorHelpers.send_error(conn, 422, "connection_not_found", "Connection could not be resolved")
  end

  defp handle_error(conn, %Ecto.Changeset{} = changeset) do
    cond do
      Keyword.has_key?(changeset.errors, :external_id) ->
        handle_error(conn, :missing_external_id)

      true ->
        handle_error(conn, :invalid_event)
    end
  end

  defp handle_error(conn, _reason) do
    ErrorHelpers.send_error(conn, 500, "event_not_accepted", "Event could not be accepted")
  end
end
