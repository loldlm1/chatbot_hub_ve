defmodule AgenticAssistantPlatformVeWeb.Plugs.OrganizationWidgetAuth do
  import Plug.Conn

  alias AgenticAssistantPlatformVe.OrganizationWidget
  alias AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers
  alias AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimit

  @parent_origin_header "x-widget-parent-origin"

  def init(opts), do: opts

  def call(conn, _opts) do
    organization_public_id = organization_public_id(conn)

    with {:ok, raw_token} <- bearer_token(conn),
         origin when is_binary(origin) <- origin(conn),
         organization_public_id when is_binary(organization_public_id) <- organization_public_id,
         {:ok,
          %{
            widget_key: widget_key,
            runtime_scope: runtime_scope,
            organization: organization,
            settings: settings
          }} <-
           OrganizationWidget.verify_token(
             organization_public_id,
             raw_token,
             origin,
             ["organization_widget:chat"]
           ) do
      conn
      |> assign(:assistant_runtime_scope, runtime_scope)
      |> assign(:organization, organization)
      |> assign(:organization_public_id, organization_public_id)
      |> assign(:organization_widget_origin, origin)
      |> assign(:organization_widget_key_id, widget_key.id)
      |> assign(:organization_widget_settings, settings)
    else
      {:error, _reason} ->
        send_auth_error(conn, organization_public_id)

      _other ->
        send_auth_error(conn, organization_public_id)
    end
  end

  defp bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when token != "" -> {:ok, token}
      ["bearer " <> token] when token != "" -> {:ok, token}
      _other -> {:error, :missing_authorization}
    end
  end

  defp send_auth_error(conn, organization_public_id) do
    case WidgetRateLimit.hit_auth_failure(conn, organization_public_id) do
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

  defp organization_public_id(conn) do
    conn.params["organization_public_id"] ||
      conn.query_params["organization_public_id"] ||
      conn.body_params["organization_public_id"]
  end

  defp origin(conn) do
    conn.assigns[:organization_widget_origin] ||
      conn |> get_req_header(@parent_origin_header) |> List.first() ||
      conn |> get_req_header("origin") |> List.first()
  end
end
