defmodule AgenticAssistantPlatformVeWeb.Api.V1.Integrations.ErrorHelpers do
  import Plug.Conn
  import Phoenix.Controller

  def send_error(conn, status, code, message) do
    conn
    |> put_status(status)
    |> json(%{error: %{code: code, message: message}})
    |> halt()
  end
end
