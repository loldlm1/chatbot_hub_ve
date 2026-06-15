defmodule AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimit do
  import Plug.Conn

  alias AgenticAssistantPlatformVe.RateLimit
  alias AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers

  def init(opts), do: opts

  def call(conn, opts) do
    mode = Keyword.fetch!(opts, :mode)
    key = key_for(conn, mode)
    {scale, limit} = limit_for(mode)

    case RateLimit.hit(key, scale, limit) do
      {:allow, _count} ->
        conn

      {:deny, retry_after} ->
        conn
        |> put_resp_header("retry-after", retry_after_seconds(retry_after))
        |> ErrorHelpers.send_error(429, error_code(mode), "Too many requests")
    end
  end

  def hit_auth_failure(conn, tenant_public_id) do
    {scale, limit} = limit_for(:auth_failure)

    key =
      "widget:auth:failure:#{tenant_public_id || "unknown"}:#{origin(conn) || "unknown"}:#{remote_ip(conn)}"

    case RateLimit.hit(key, scale, limit) do
      {:allow, _count} -> :ok
      {:deny, retry_after} -> {:rate_limited, retry_after}
    end
  end

  defp key_for(conn, :session_create) do
    "widget:session:create:#{scope_public_id(conn)}:#{origin(conn)}:#{remote_ip(conn)}"
  end

  defp key_for(conn, :session_snapshot) do
    "widget:session:snapshot:#{scope_public_id(conn)}:#{conn.path_params["session_id"]}:#{remote_ip(conn)}"
  end

  defp key_for(conn, :message_create) do
    "widget:message:create:#{scope_public_id(conn)}:#{conn.path_params["session_id"]}:#{remote_ip(conn)}"
  end

  defp key_for(conn, :message_stream) do
    "widget:message:stream:#{scope_public_id(conn)}:#{conn.path_params["session_id"]}:#{remote_ip(conn)}"
  end

  defp limit_for(mode) do
    config =
      :agentic_assistant_platform_ve
      |> Application.get_env(:widget_rate_limits, [])
      |> Keyword.fetch!(mode)

    {Keyword.fetch!(config, :scale), Keyword.fetch!(config, :limit)}
  end

  defp error_code(:session_snapshot), do: "session_snapshot_rate_limited"
  defp error_code(_mode), do: "rate_limited"

  defp scope_public_id(conn) do
    organization_public_id =
      conn.assigns[:organization_public_id] ||
        conn.params["organization_public_id"] ||
        conn.query_params["organization_public_id"] ||
        conn.body_params["organization_public_id"]

    tenant_public_id =
      conn.assigns[:tenant_public_id] ||
        conn.params["tenant_public_id"] ||
        conn.query_params["tenant_public_id"] ||
        conn.body_params["tenant_public_id"]

    cond do
      is_binary(organization_public_id) and organization_public_id != "" ->
        "organization:#{organization_public_id}"

      is_binary(tenant_public_id) and tenant_public_id != "" ->
        "tenant:#{tenant_public_id}"

      true ->
        "unknown"
    end
  end

  defp origin(conn),
    do:
      conn.assigns[:widget_origin] ||
        conn.assigns[:organization_widget_origin] ||
        conn |> get_req_header("origin") |> List.first()

  defp remote_ip(conn), do: conn.remote_ip |> :inet.ntoa() |> to_string()

  defp retry_after_seconds(retry_after),
    do: retry_after |> div(1000) |> max(1) |> Integer.to_string()
end
