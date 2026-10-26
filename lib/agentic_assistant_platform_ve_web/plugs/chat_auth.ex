defmodule AgenticAssistantPlatformVeWeb.Plugs.ChatAuth do
  @moduledoc "Digest-derived browser scope, exact actual Origin and bounded request admission."
  import Plug.Conn
  alias AgenticAssistantPlatformVe.{ApiKeys, RateLimit, Tenants}
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin
  alias AgenticAssistantPlatformVeWeb.Api.V2.Chat.ErrorHelpers
  alias AgenticAssistantPlatformVeWeb.Plugs.ChatPreflight

  def init(opts), do: opts

  def call(conn, _) do
    conn = negotiate_cors(conn)

    with {:allow, _} <- RateLimit.hit({:chat_requests, conn.remote_ip}, 60_000, 120),
         {:ok, token} <- token(conn),
         {:ok, %{scope: scope, api_key: key}} <-
           ApiKeys.verify_token(token, "widget", ["widget:chat"]),
         {:ok, origin} <- origin(conn),
         true <- Tenants.origin_allowed?(scope, origin) do
      conn
      |> assign(:tenant_scope, scope)
      |> assign(:chat_key_id, key.id)
      |> assign(:chat_origin, origin)
      |> put_resp_header("access-control-allow-origin", origin)
      |> put_resp_header("vary", "Origin")
      |> put_resp_header("access-control-expose-headers", "retry-after, x-request-id")
      |> put_resp_header("cache-control", "no-store")
    else
      {:deny, _} ->
        ErrorHelpers.send_error(conn, :rate_limited)

      false ->
        denied(conn, :origin_not_allowed)

      {:error, reason}
      when reason in [:origin_not_allowed, :insufficient_scope, :tenant_inactive] ->
        denied(conn, reason)

      _ ->
        denied(conn, :unauthorized)
    end
  end

  defp negotiate_cors(conn), do: ChatPreflight.negotiate_cors(conn)

  def token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when byte_size(token) in 1..256 -> {:ok, token}
      _ -> {:error, :unauthorized}
    end
  end

  def origin(conn) do
    with [origin] when byte_size(origin) <= 512 <- get_req_header(conn, "origin"),
         {:ok, ^origin} <- TenantOrigin.normalize_origin(origin),
         do: {:ok, origin},
         else: (_ -> {:error, :origin_not_allowed})
  end

  defp denied(conn, reason) do
    case RateLimit.hit({:chat_auth_failure, conn.remote_ip}, 60_000, 5) do
      {:allow, _} -> ErrorHelpers.send_error(conn, reason)
      _ -> ErrorHelpers.send_error(conn, :rate_limited)
    end
  end
end
