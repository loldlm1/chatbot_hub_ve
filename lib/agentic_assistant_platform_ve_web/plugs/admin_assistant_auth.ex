defmodule AgenticAssistantPlatformVeWeb.Plugs.AdminAssistantAuth do
  @moduledoc "Digest-backed staff capability and same-origin HTTPS; contexts recheck Rails authority."
  import Plug.Conn
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.Sessions
  def init(opts), do: opts

  def call(conn, _) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, ref} <- Sessions.authenticate(token),
         {:ok, _, integration} <- Sessions.snapshot(ref, ["pending", "ready"]) do
      if valid_transport?(conn, integration),
        do: assign(conn, :admin_assistant_ref, ref),
        else: refuse(conn, 403, "admin_transport_required")
    else
      _ -> refuse(conn, 401, "admin_authorization_required")
    end
  end

  def valid_transport?(conn, integration) do
    valid_origin?(conn, integration) and
      get_req_header(conn, "origin") in [[], [integration.audience]] and
      get_req_header(conn, "sec-fetch-site") in [[], ["same-origin"], ["none"]]
  end

  def valid_origin?(conn, integration) do
    audience = URI.parse(integration.audience)

    conn.scheme == :https and audience.scheme == "https" and
      audience.host == conn.host and audience.port == conn.port
  end

  def refuse(conn, status, error),
    do:
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_content_type("application/json")
      |> send_resp(status, Jason.encode!(%{error: error}))
      |> halt()
end
