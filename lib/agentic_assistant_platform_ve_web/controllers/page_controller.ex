defmodule AgenticAssistantPlatformVeWeb.PageController do
  use AgenticAssistantPlatformVeWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
