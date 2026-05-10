defmodule ChatbotHubVeWeb.Api.V1.Widget.ConfigController do
  use ChatbotHubVeWeb, :controller

  alias ChatbotHubVe.Widget

  def show(conn, _params) do
    with {:ok, config} <- Widget.public_config(conn.assigns.tenant_scope) do
      json(conn, %{config: config})
    end
  end
end
