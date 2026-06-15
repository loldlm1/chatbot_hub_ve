defmodule AgenticAssistantPlatformVeWeb.HealthController do
  use AgenticAssistantPlatformVeWeb, :controller

  def show(conn, _params) do
    json(conn, %{
      status: "ok",
      app: "agentic_assistant_platform_ve"
    })
  end
end
