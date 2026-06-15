defmodule AgenticAssistantPlatformVeWeb.Api.V1.Widget.PreflightController do
  use AgenticAssistantPlatformVeWeb, :controller

  def options(conn, _params), do: send_resp(conn, 204, "")
end
