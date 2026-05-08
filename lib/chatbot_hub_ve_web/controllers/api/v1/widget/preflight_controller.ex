defmodule ChatbotHubVeWeb.Api.V1.Widget.PreflightController do
  use ChatbotHubVeWeb, :controller

  def options(conn, _params), do: send_resp(conn, 204, "")
end
