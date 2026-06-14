defmodule ChatbotHubVeWeb.Api.V1.OrganizationWidget.ConfigController do
  use ChatbotHubVeWeb, :controller

  alias ChatbotHubVe.OrganizationWidget

  def show(conn, _params) do
    with {:ok, config} <- OrganizationWidget.public_config(conn.assigns.organization) do
      json(conn, %{config: config})
    end
  end
end
