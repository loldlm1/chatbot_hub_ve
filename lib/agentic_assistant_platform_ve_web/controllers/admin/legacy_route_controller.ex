defmodule AgenticAssistantPlatformVeWeb.Admin.LegacyRouteController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.Tenants

  @operations_filter_keys ~w(
    cursor diagnosis evidence_level from model outcome page page_size phase route sort to
  )
  @model_statuses ["all" | OpenRouterModel.statuses()]

  def models(conn, _params) do
    redirect_with_query(conn, ~p"/admin/runtime/models", model_filters(conn.query_params))
  end

  def jobs(conn, _params), do: redirect(conn, to: ~p"/admin/system/jobs")

  def activity(conn, %{"tenant_id" => tenant_id}) do
    tenant_redirect(
      conn,
      tenant_id,
      ~p"/admin/tenants/#{tenant_id}/llm-operations",
      operation_filters(conn.query_params)
    )
  end

  def session(conn, %{"tenant_id" => tenant_id, "session_id" => session_id}) do
    tenant_redirect(
      conn,
      tenant_id,
      ~p"/admin/tenants/#{tenant_id}/conversations/#{session_id}",
      operation_filters(conn.query_params)
    )
  end

  def turn(conn, %{"tenant_id" => tenant_id, "turn_id" => turn_id}) do
    tenant_redirect(
      conn,
      tenant_id,
      ~p"/admin/tenants/#{tenant_id}/turns/#{turn_id}",
      operation_filters(conn.query_params)
    )
  end

  def attempt(conn, %{"tenant_id" => tenant_id, "attempt_id" => attempt_id}) do
    tenant_redirect(
      conn,
      tenant_id,
      ~p"/admin/tenants/#{tenant_id}/attempts/#{attempt_id}",
      operation_filters(conn.query_params)
    )
  end

  def catalog(conn, %{"tenant_id" => tenant_id}) do
    tenant_redirect(conn, tenant_id, ~p"/admin/tenants/#{tenant_id}/knowledge/catalog")
  end

  def catalog_product(conn, %{"tenant_id" => tenant_id, "product_id" => product_id}) do
    tenant_redirect(
      conn,
      tenant_id,
      ~p"/admin/tenants/#{tenant_id}/knowledge/catalog/#{product_id}"
    )
  end

  def rag(conn, %{"tenant_id" => tenant_id}) do
    tenant_redirect(conn, tenant_id, ~p"/admin/tenants/#{tenant_id}/knowledge/rag")
  end

  def connections(conn, %{"tenant_id" => tenant_id}) do
    tenant_redirect(
      conn,
      tenant_id,
      ~p"/admin/tenants/#{tenant_id}/integrations/connections"
    )
  end

  def sync_runs(conn, %{"tenant_id" => tenant_id}) do
    tenant_redirect(conn, tenant_id, ~p"/admin/tenants/#{tenant_id}/integrations/sync-runs")
  end

  def api_keys(conn, %{"tenant_id" => tenant_id}) do
    tenant_redirect(conn, tenant_id, ~p"/admin/tenants/#{tenant_id}/settings/api-keys")
  end

  defp tenant_redirect(conn, tenant_id, destination, query_params \\ []) do
    _tenant = Tenants.get_tenant!(tenant_id)
    redirect_with_query(conn, destination, query_params)
  end

  defp redirect_with_query(conn, destination, []), do: redirect(conn, to: destination)

  defp redirect_with_query(conn, destination, query_params) do
    redirect(conn, to: destination <> "?" <> URI.encode_query(query_params))
  end

  defp operation_filters(params), do: allowlisted_query(params, @operations_filter_keys)

  defp model_filters(%{"status" => status}) when status in @model_statuses,
    do: [{"status", status}]

  defp model_filters(_params), do: []

  defp allowlisted_query(params, keys) do
    Enum.flat_map(keys, fn key ->
      case Map.get(params, key) do
        value when is_binary(value) and byte_size(value) <= 256 ->
          if String.valid?(value) and not String.contains?(value, ["\0", "\r", "\n"]) do
            [{key, value}]
          else
            []
          end

        _value ->
          []
      end
    end)
  end
end
