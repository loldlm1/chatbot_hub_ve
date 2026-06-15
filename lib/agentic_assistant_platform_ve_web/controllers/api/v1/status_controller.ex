defmodule AgenticAssistantPlatformVeWeb.Api.V1.StatusController do
  use AgenticAssistantPlatformVeWeb, :controller

  def show(conn, _params) do
    json(conn, %{
      status: "ok",
      api_version: "v1",
      app: "agentic_assistant_platform_ve",
      first_vertical: "ecommerce"
    })
  end
end
