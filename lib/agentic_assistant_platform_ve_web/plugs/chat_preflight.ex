defmodule AgenticAssistantPlatformVeWeb.Plugs.ChatPreflight do
  @moduledoc "Unauthenticated CORS negotiation grants no conversation or provider authority."
  import Plug.Conn
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Tenants.Tenant, Tenants.TenantOrigin}
  alias AgenticAssistantPlatformVeWeb.Plugs.ChatAuth
  alias AgenticAssistantPlatformVeWeb.Api.V2.Chat.ErrorHelpers

  @headers ~w(authorization content-type x-conversation-capability last-event-id x-debug-session-id)
  def init(opts), do: opts

  def call(conn, _) do
    with {:ok, origin} <- ChatAuth.origin(conn),
         [method] when method in ["GET", "POST"] <-
           get_req_header(conn, "access-control-request-method"),
         true <- allowed_headers?(get_req_header(conn, "access-control-request-headers")),
         true <- configured_origin?(origin) do
      conn
      |> put_resp_header("access-control-allow-origin", origin)
      |> put_resp_header(
        "vary",
        "Origin, Access-Control-Request-Method, Access-Control-Request-Headers"
      )
      |> put_resp_header("access-control-allow-methods", "GET, POST, OPTIONS")
      |> put_resp_header("access-control-allow-headers", Enum.join(@headers, ", "))
      |> put_resp_header("access-control-max-age", "300")
      |> send_resp(204, "")
      |> halt()
    else
      _ -> ErrorHelpers.send_error(conn, :origin_not_allowed)
    end
  end

  def configured_origin?(origin) do
    Repo.exists?(
      from(o in TenantOrigin,
        join: t in Tenant,
        on: t.id == o.tenant_id,
        where: o.origin == ^origin and o.status == "active" and t.status == "active"
      ),
      log: false,
      telemetry_event: nil
    )
  end

  def negotiate_cors(%{private: %{chat_cors_negotiated: true}} = conn), do: conn

  def negotiate_cors(conn) do
    conn =
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_private(:chat_cors_negotiated, true)

    with {:ok, origin} <- ChatAuth.origin(conn),
         true <- configured_origin?(origin) do
      conn
      |> put_resp_header("access-control-allow-origin", origin)
      |> put_resp_header("vary", "Origin")
      |> put_resp_header("access-control-expose-headers", "retry-after, x-request-id")
    else
      _ -> conn
    end
  end

  defp allowed_headers?([]), do: true

  defp allowed_headers?([value]) when byte_size(value) <= 512 do
    headers =
      value |> String.downcase() |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

    length(headers) <= 5 and headers -- @headers == []
  end

  defp allowed_headers?(_), do: false
end
