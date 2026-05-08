defmodule ChatbotHubVeWeb.Api.V1.StatusController do
  use ChatbotHubVeWeb, :controller

  def show(conn, _params) do
    json(conn, %{
      status: "ok",
      api_version: "v1",
      app: "chatbot_hub_ve",
      first_vertical: "ecommerce"
    })
  end
end
