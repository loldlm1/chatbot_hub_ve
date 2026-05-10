defmodule ChatbotHubVeWeb.Plugs.WidgetCors do
  import Plug.Conn

  alias ChatbotHubVe.Tenants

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
    tenant_public_id = tenant_public_id(conn)

    cond do
      allowed_origin?(tenant_public_id, origin) ->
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
        |> assign(:widget_origin, origin)
        |> assign(:tenant_public_id, tenant_public_id)

      allowed_origin?(tenant_public_id, parent_origin) ->
        conn
        |> put_resp_header("vary", "origin, #{@parent_origin_header}")
        |> assign(:widget_cors_allowed?, true)
        |> assign(:widget_cors_mode, :iframe)
        |> assign(:widget_origin, parent_origin)
        |> assign(:widget_request_origin, origin)
        |> assign(:tenant_public_id, tenant_public_id)

      true ->
        assign(conn, :widget_cors_allowed?, false)
    end
  end

  defp allowed_origin?(tenant_public_id, origin)
       when is_binary(tenant_public_id) and is_binary(origin) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         {:ok, scope} <- Tenants.ensure_active_scope(scope) do
      Tenants.origin_allowed?(scope, origin)
    else
      _error -> false
    end
  end

  defp allowed_origin?(_tenant_public_id, _origin), do: false

  defp request_origin(conn), do: conn |> get_req_header("origin") |> List.first()

  defp parent_origin(conn), do: conn |> get_req_header(@parent_origin_header) |> List.first()

  defp tenant_public_id(conn) do
    conn.params["tenant_public_id"] ||
      conn.query_params["tenant_public_id"] ||
      conn.body_params["tenant_public_id"]
  end
end
