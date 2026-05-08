defmodule ChatbotHubVeWeb.HealthController do
  use ChatbotHubVeWeb, :controller

  def show(conn, _params) do
    json(conn, %{
      status: "ok",
      app: "chatbot_hub_ve"
    })
  end
end
