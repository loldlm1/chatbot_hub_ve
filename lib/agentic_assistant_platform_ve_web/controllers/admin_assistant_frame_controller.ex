defmodule AgenticAssistantPlatformVeWeb.AdminAssistantFrameController do
  use AgenticAssistantPlatformVeWeb, :controller
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.Integrations
  alias AgenticAssistantPlatformVeWeb.Plugs.AdminAssistantAuth

  plug :accepts, ["html"]

  def show(conn, %{"integration_id" => id}) do
    with {:ok, integration} <- Integrations.get(id),
         true <- AdminAssistantAuth.valid_origin?(conn, integration) do
      policy =
        "default-src 'self'; base-uri 'none'; form-action 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'; font-src 'self'; object-src 'none'; frame-ancestors " <>
          integration.issuer

      conn
      |> put_resp_header("content-security-policy", policy)
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("referrer-policy", "no-referrer")
      |> put_resp_header("x-content-type-options", "nosniff")
      |> delete_resp_header("x-frame-options")
      |> render(:show,
        layout: false,
        integration_id: integration.id,
        parent_origin: integration.issuer
      )
    else
      _ -> conn |> put_resp_header("cache-control", "no-store") |> send_resp(404, "Not Found")
    end
  end
end
