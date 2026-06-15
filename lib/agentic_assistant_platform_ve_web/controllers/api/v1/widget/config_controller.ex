defmodule AgenticAssistantPlatformVeWeb.Api.V1.Widget.ConfigController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.Widget

  def show(conn, _params) do
    with {:ok, config} <- Widget.public_config(conn.assigns.tenant_scope) do
      json(conn, %{config: config})
    end
  end
end
