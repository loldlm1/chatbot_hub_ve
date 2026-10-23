defmodule AgenticAssistantPlatformVeWeb.Plugs.WidgetAuth do
  import Plug.Conn

  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers
  alias AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimit

  @parent_origin_header "x-widget-parent-origin"

  def init(opts), do: opts

  def call(conn, _opts) do
    tenant_public_id = tenant_public_id(conn)

    with :ok <- ensure_cors_allowed(conn),
         {:ok, raw_token} <- bearer_token(conn),
         origin when is_binary(origin) <- origin(conn),
         tenant_public_id when is_binary(tenant_public_id) <- tenant_public_id,
         {:ok, %{api_key: api_key, scope: scope}} <-
           ApiKeys.verify_widget_token(tenant_public_id, raw_token, origin, ["widget:chat"]) do
      conn
      |> assign(:tenant_scope, scope)
      |> assign(:tenant_public_id, tenant_public_id)
      |> assign(:widget_origin, origin)
      |> assign(:widget_api_key_id, api_key.id)
    else
      {:error, _reason} ->
        send_auth_error(conn, tenant_public_id)

      _other ->
        send_auth_error(conn, tenant_public_id)
    end
  end

  defp ensure_cors_allowed(%Plug.Conn{assigns: %{widget_cors_allowed?: true}}), do: :ok
  defp ensure_cors_allowed(_conn), do: {:error, :origin_not_allowed}

  defp bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when token != "" -> {:ok, token}
      ["bearer " <> token] when token != "" -> {:ok, token}
      _other -> {:error, :missing_authorization}
    end
  end

  defp send_auth_error(conn, tenant_public_id) do
    case WidgetRateLimit.hit_auth_failure(conn, tenant_public_id) do
      :ok ->
        ErrorHelpers.send_error(conn, 401, "unauthorized", "Unauthorized")

      {:rate_limited, retry_after} ->
        conn
        |> put_resp_header(
          "retry-after",
          (retry_after + 999) |> div(1000) |> max(1) |> Integer.to_string()
        )
        |> ErrorHelpers.send_error(429, "rate_limited", "Too many requests")
    end
  end

  defp tenant_public_id(conn) do
    conn.params["tenant_public_id"] ||
      conn.query_params["tenant_public_id"] ||
      conn.body_params["tenant_public_id"]
  end

  defp origin(conn) do
    conn.assigns[:widget_origin] ||
      conn |> get_req_header(@parent_origin_header) |> List.first() ||
      conn |> get_req_header("origin") |> List.first()
  end
end
