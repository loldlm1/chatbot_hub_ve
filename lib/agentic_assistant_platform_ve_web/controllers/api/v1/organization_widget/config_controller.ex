defmodule AgenticAssistantPlatformVeWeb.Api.V1.OrganizationWidget.ConfigController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.OrganizationWidget

  def show(conn, _params) do
    with {:ok, config} <- OrganizationWidget.public_config(conn.assigns.organization) do
      json(conn, %{config: config})
    end
  end
end
