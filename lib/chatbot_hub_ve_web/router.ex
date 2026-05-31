defmodule ChatbotHubVeWeb.Router do
  use ChatbotHubVeWeb, :router

  import ChatbotHubVeWeb.AdminAuth

  @browser_security_headers %{
    "content-security-policy" =>
      [
        "default-src 'self'",
        "base-uri 'self'",
        "form-action 'self'",
        "frame-ancestors 'self'",
        "script-src 'self' 'unsafe-inline'",
        "style-src 'self' 'unsafe-inline'",
        "img-src 'self' data: https:",
        "font-src 'self' data:",
        "connect-src 'self' ws: wss:",
        "object-src 'none'"
      ]
      |> Enum.join("; ")
  }

  @widget_frame_security_headers %{
    "content-security-policy" =>
      [
        "default-src 'self'",
        "base-uri 'none'",
        "form-action 'none'",
        "script-src 'self'",
        "style-src 'self' 'unsafe-inline'",
        "connect-src 'self'",
        "img-src 'self' data: https:",
        "font-src 'self'",
        "frame-ancestors *",
        "object-src 'none'"
      ]
      |> Enum.join("; ")
  }

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ChatbotHubVeWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, @browser_security_headers
    plug :fetch_current_operator
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :widget_frame do
    plug :accepts, ["html"]
    plug :put_secure_browser_headers, @widget_frame_security_headers
  end

  pipeline :widget_cors do
    plug ChatbotHubVeWeb.Plugs.WidgetCors
  end

  pipeline :widget_auth do
    plug ChatbotHubVeWeb.Plugs.WidgetAuth
  end

  pipeline :integration_catalog_events do
    plug ChatbotHubVeWeb.Plugs.IntegrationAuth, scopes: ["integration:catalog:events"]
    plug ChatbotHubVeWeb.Plugs.IntegrationTimestamp
  end

  pipeline :admin_authenticated do
    plug :require_authenticated_operator
  end

  pipeline :admin_redirect_authenticated do
    plug :redirect_if_operator_is_authenticated
  end

  scope "/", ChatbotHubVeWeb do
    pipe_through :api

    get "/up", HealthController, :show
  end

  scope "/", ChatbotHubVeWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  scope "/admin", ChatbotHubVeWeb.Admin, as: :admin do
    pipe_through [:browser, :admin_redirect_authenticated]

    get "/login", SessionController, :new
    post "/login", SessionController, :create
  end

  scope "/admin", ChatbotHubVeWeb.Admin, as: :admin do
    pipe_through [:browser, :admin_authenticated]

    delete "/logout", SessionController, :delete

    live_session :admin,
      on_mount: [{ChatbotHubVeWeb.AdminAuth, :ensure_authenticated}] do
      live "/", DashboardLive
      live "/economics", EconomicsLive.Index
      live "/tenants", TenantsLive.Index
      live "/tenants/:id", TenantsLive.Show
      live "/tenants/:tenant_id/api-keys", ApiKeysLive.Index
      live "/tenants/:tenant_id/connections", ConnectionsLive.Index
      live "/tenants/:tenant_id/catalog", CatalogLive.Index
      live "/tenants/:tenant_id/catalog/:product_id", CatalogLive.Show
      live "/tenants/:tenant_id/sync-runs", SyncRunsLive.Index
      live "/tenants/:tenant_id/rag", RagLive.Index
      live "/tenants/:tenant_id/activity", ActivityLive.Show
      live "/tenants/:tenant_id/chat-sessions/:session_id", ChatSessionsLive.Show
      live "/tenants/:tenant_id/chat-turns/:turn_id", ChatTurnsLive.Show
      live "/tenants/:tenant_id/llm-attempts/:attempt_id", LLMAttemptsLive.Show
      live "/jobs", JobsLive.Index
      live "/openrouter-models", OpenRouterModelsLive.Index
    end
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

    get "/config", Widget.ConfigController, :show
    post "/sessions", Widget.SessionController, :create
    get "/sessions/:session_id", Widget.SessionController, :show
    post "/sessions/:session_id/messages", Widget.MessageController, :create
    post "/sessions/:session_id/messages/stream", Widget.MessageStreamController, :create
    post "/sessions/:session_id/turns/stream", Widget.TurnStreamController, :create
    post "/sessions/:session_id/turns/:turn_id/retry/stream", Widget.TurnStreamController, :retry
  end

  scope "/api/v1/integrations/catalog", ChatbotHubVeWeb.Api.V1.Integrations,
    as: :api_v1_integrations_catalog do
    pipe_through [:api, :integration_catalog_events]

    post "/sync-request", CatalogController, :sync_request
    post "/product-updated", CatalogController, :product_updated
    post "/product-deleted", CatalogController, :product_deleted
  end

  scope "/widget/v1", ChatbotHubVeWeb.Widget, as: :widget do
    pipe_through :widget_frame

    get "/embed.js", EmbedController, :show
    get "/frame", FrameController, :show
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
