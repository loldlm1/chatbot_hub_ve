defmodule AgenticAssistantPlatformVeWeb.AdminAssistantSessionController do
  use AgenticAssistantPlatformVeWeb, :controller
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Integrations, Sessions}
  alias AgenticAssistantPlatformVeWeb.Plugs.AdminAssistantAuth

  def create(conn, params) do
    with {:ok, integration} <- Integrations.get(params["integration_id"]),
         true <- AdminAssistantAuth.valid_transport?(conn, integration),
         {:ok, handoff} <-
           Sessions.bootstrap(
             integration.id,
             params["assertion"],
             params["nonce"],
             params["parent_origin"]
           ) do
      conn |> put_resp_header("cache-control", "no-store") |> put_status(201) |> json(handoff)
    else
      _ -> AdminAssistantAuth.refuse(conn, 401, "admin_authorization_required")
    end
  end

  def renew(conn, params) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, ref, integration} <- Sessions.renewal_ref(token),
         true <- AdminAssistantAuth.valid_transport?(conn, integration),
         {:ok, handoff} <-
           Sessions.renew(ref, params["assertion"], params["nonce"], params["parent_origin"]) do
      conn |> put_resp_header("cache-control", "no-store") |> json(handoff)
    else
      _ -> AdminAssistantAuth.refuse(conn, 401, "admin_authorization_required")
    end
  end

  def delete(conn, _) do
    with :ok <- Sessions.revoke(conn.assigns.admin_assistant_ref) do
      conn |> put_resp_header("cache-control", "no-store") |> send_resp(204, "")
    else
      _ -> AdminAssistantAuth.refuse(conn, 401, "admin_authorization_required")
    end
  end

  def callback(conn, params) do
    with {:ok, integration} <- Sessions.callback_integration(params["state"]),
         true <- AdminAssistantAuth.valid_origin?(conn, integration),
         {:ok, %{connected: true}} <- Sessions.complete_oauth(params) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("referrer-policy", "no-referrer")
      |> put_resp_header("content-security-policy", "default-src 'none'; frame-ancestors 'none'")
      |> text("Conexión autorizada. Puedes cerrar esta ventana y volver al asistente.")
    else
      _ -> AdminAssistantAuth.refuse(conn, 401, "admin_authorization_required")
    end
  end
end
