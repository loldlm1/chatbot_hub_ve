defmodule ChatbotHubVeWeb.PageController do
  use ChatbotHubVeWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
