defmodule AgenticAssistantPlatformVeWeb.Widget.EmbedController do
  use AgenticAssistantPlatformVeWeb, :controller

  # sobelow_skip ["Traversal.SendFile"]
  def show(conn, _params) do
    path =
      Path.join(
        :code.priv_dir(:agentic_assistant_platform_ve),
        "static/assets/js/widget_loader.js"
      )

    if File.exists?(path) do
      conn
      |> put_resp_header("cache-control", "public, max-age=300")
      |> put_resp_content_type("application/javascript")
      |> send_file(200, path)
    else
      send_resp(conn, 404, "Widget loader asset is not built")
    end
  end
end
