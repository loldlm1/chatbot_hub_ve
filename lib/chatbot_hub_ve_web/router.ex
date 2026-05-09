defmodule ChatbotHubVeWeb.Router do
  use ChatbotHubVeWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ChatbotHubVeWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :widget_cors do
    plug ChatbotHubVeWeb.Plugs.WidgetCors
  end

  pipeline :widget_auth do
    plug ChatbotHubVeWeb.Plugs.WidgetAuth
  end

  scope "/", ChatbotHubVeWeb do
    pipe_through :api

    get "/up", HealthController, :show
  end

  scope "/", ChatbotHubVeWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  scope "/api/v1", ChatbotHubVeWeb.Api.V1, as: :api_v1 do
    pipe_through :api

    get "/status", StatusController, :show
  end

  scope "/api/v1", ChatbotHubVeWeb.Api.V1, as: :api_v1 do
    pipe_through [:api, :widget_cors]

    options "/widget/*path", Widget.PreflightController, :options
  end

  scope "/api/v1/widget", ChatbotHubVeWeb.Api.V1, as: :api_v1_widget do
    pipe_through [:api, :widget_cors, :widget_auth]

    post "/sessions", Widget.SessionController, :create
    get "/sessions/:session_id", Widget.SessionController, :show
    post "/sessions/:session_id/messages", Widget.MessageController, :create
    post "/sessions/:session_id/messages/stream", Widget.MessageStreamController, :create
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:chatbot_hub_ve, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ChatbotHubVeWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
