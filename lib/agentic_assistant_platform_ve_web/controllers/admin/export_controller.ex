defmodule AgenticAssistantPlatformVeWeb.Admin.ExportController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.AdminOperations.SanitizedExport
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  def session(conn, %{"tenant_id" => tenant_id, "session_id" => session_id}) do
    export_resource(conn, tenant_id, "session", session_id, fn scope ->
      SanitizedExport.session(scope, session_id)
    end)
  end

  def turn(conn, %{"tenant_id" => tenant_id, "turn_id" => turn_id}) do
    export_resource(conn, tenant_id, "turn", turn_id, fn scope ->
      SanitizedExport.turn(scope, turn_id)
    end)
  end

  def attempt(conn, %{"tenant_id" => tenant_id, "attempt_id" => attempt_id}) do
    export_resource(conn, tenant_id, "attempt", attempt_id, fn scope ->
      SanitizedExport.attempt(scope, attempt_id)
    end)
  end

  def analytics(conn, %{"tenant_id" => tenant_id} = params) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case Filters.parse(params, tenant_scope: tenant.id) do
      {:ok, filters} ->
        deliver(conn, scope, "analytics", nil, fn ->
          SanitizedExport.analytics(scope, filters)
        end)

      {:error, filters, _errors} ->
        audit_rejected(
          conn,
          scope,
          "analytics",
          nil,
          SanitizedExport.filters_hash(Filters.to_query_params(filters))
        )

        generic_error(conn, 422)
    end
  end

  defp export_resource(conn, tenant_id, kind, resource_id, builder) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)
    deliver(conn, scope, kind, resource_id, fn -> builder.(scope) end)
  end

  defp deliver(conn, scope, kind, resource_id, builder) do
    case builder.() do
      {:ok, export} ->
        case audit(conn, scope, export, resource_id, "succeeded") do
          {:ok, _event} -> send_export(conn, export)
          {:error, _changeset} -> generic_error(conn, 503)
        end

      {:error, :not_found} ->
        audit_rejected(conn, scope, kind, resource_id, SanitizedExport.filters_hash(%{}))
        generic_error(conn, 404)

      {:error, _reason} ->
        audit_rejected(conn, scope, kind, resource_id, SanitizedExport.filters_hash(%{}))
        generic_error(conn, 422)
    end
  end

  defp audit(conn, scope, export, resource_id, result) do
    AdminAudit.record_conn(conn, conn.assigns.current_operator, "admin.export",
      tenant_scope: scope,
      target_type: "sanitized_export",
      target_id: resource_id,
      metadata: %{
        kind: export.kind,
        scope: "tenant",
        filters_hash: export.filters_hash,
        row_count: export.row_count,
        result: result
      }
    )
  end

  defp audit_rejected(conn, scope, kind, resource_id, filters_hash) do
    AdminAudit.record_conn(conn, conn.assigns.current_operator, "admin.export",
      tenant_scope: scope,
      target_type: "sanitized_export",
      target_id: resource_id,
      metadata: %{
        kind: kind,
        scope: "tenant",
        filters_hash: filters_hash,
        row_count: 0,
        result: "rejected"
      }
    )
  end

  # Export content is built by SanitizedExport's allowlists and byte limits.
  # sobelow_skip ["XSS.SendResp"]
  defp send_export(conn, export) do
    conn
    |> put_resp_header("content-type", export.content_type)
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{export.filename}"))
    |> put_resp_header("cache-control", "no-store, private, max-age=0")
    |> put_resp_header("pragma", "no-cache")
    |> put_resp_header("expires", "0")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> send_resp(200, export.content)
  end

  defp generic_error(conn, status) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> send_resp(status, "Export unavailable.")
  end
end
