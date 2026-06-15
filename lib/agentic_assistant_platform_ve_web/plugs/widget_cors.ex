defmodule AgenticAssistantPlatformVeWeb.Plugs.WidgetCors do
  import Plug.Conn

  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Tenants

  @parent_origin_header "x-widget-parent-origin"

  def init(opts), do: opts

  def call(%Plug.Conn{method: "OPTIONS"} = conn, _opts) do
    conn
    |> fetch_query_params()
    |> maybe_put_cors_headers()
    |> case do
      %{assigns: %{widget_cors_allowed?: true, widget_cors_mode: :direct}} = conn ->
        conn
        |> send_resp(204, "")
        |> halt()

      conn ->
        conn
        |> send_resp(403, "")
        |> halt()
    end
  end

  def call(conn, _opts) do
    conn
    |> fetch_query_params()
    |> maybe_put_cors_headers()
  end

  defp maybe_put_cors_headers(conn) do
    origin = request_origin(conn)
    parent_origin = parent_origin(conn)
    scope = widget_scope(conn)

    cond do
      allowed_origin?(scope, origin) ->
        conn
        |> put_resp_header("access-control-allow-origin", origin)
        |> put_resp_header(
          "access-control-allow-headers",
          "authorization, content-type, #{@parent_origin_header}"
        )
        |> put_resp_header("access-control-allow-methods", "GET, POST, OPTIONS")
        |> put_resp_header("access-control-max-age", "600")
        |> put_resp_header("vary", "origin")
        |> assign(:widget_cors_allowed?, true)
        |> assign(:widget_cors_mode, :direct)
        |> assign_scope_origin(scope, origin)

      allowed_origin?(scope, parent_origin) ->
        conn
        |> put_resp_header("vary", "origin, #{@parent_origin_header}")
        |> assign(:widget_cors_allowed?, true)
        |> assign(:widget_cors_mode, :iframe)
        |> assign(:widget_request_origin, origin)
        |> assign_scope_origin(scope, parent_origin)

      true ->
        assign(conn, :widget_cors_allowed?, false)
    end
  end

  defp allowed_origin?({:tenant, tenant_public_id}, origin)
       when is_binary(tenant_public_id) and is_binary(origin) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         {:ok, scope} <- Tenants.ensure_active_scope(scope) do
      Tenants.origin_allowed?(scope, origin)
    else
      _error -> false
    end
  end

  defp allowed_origin?({:organization, organization_public_id}, origin)
       when is_binary(organization_public_id) and is_binary(origin) do
    case Organizations.get_organization_by_public_id(organization_public_id) do
      %{status: "active"} = organization -> Organizations.origin_allowed?(organization, origin)
      _other -> false
    end
  end

  defp allowed_origin?(_scope, _origin), do: false

  defp assign_scope_origin(conn, {:tenant, tenant_public_id}, origin) do
    conn
    |> assign(:widget_origin, origin)
    |> assign(:tenant_public_id, tenant_public_id)
  end

  defp assign_scope_origin(conn, {:organization, organization_public_id}, origin) do
    conn
    |> assign(:organization_widget_origin, origin)
    |> assign(:organization_public_id, organization_public_id)
  end

  defp assign_scope_origin(conn, _scope, _origin), do: conn

  defp request_origin(conn), do: conn |> get_req_header("origin") |> List.first()

  defp parent_origin(conn), do: conn |> get_req_header(@parent_origin_header) |> List.first()

  defp widget_scope(conn) do
    organization_public_id =
      conn.params["organization_public_id"] ||
        conn.query_params["organization_public_id"] ||
        conn.body_params["organization_public_id"]

    tenant_public_id =
      conn.params["tenant_public_id"] ||
        conn.query_params["tenant_public_id"] ||
        conn.body_params["tenant_public_id"]

    cond do
      is_binary(organization_public_id) and organization_public_id != "" ->
        {:organization, organization_public_id}

      is_binary(tenant_public_id) and tenant_public_id != "" ->
        {:tenant, tenant_public_id}

      true ->
        :unknown
    end
  end
end
