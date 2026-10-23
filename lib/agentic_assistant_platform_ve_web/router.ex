defmodule AgenticAssistantPlatformVeWeb.Router do
  use AgenticAssistantPlatformVeWeb, :router

  import AgenticAssistantPlatformVeWeb.AdminAuth

  @browser_security_headers %{
    "content-security-policy" =>
      [
        "default-src 'self'",
        "base-uri 'self'",
        "form-action 'self'",
        "frame-ancestors 'self'",
        "script-src 'self'",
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
    plug :put_root_layout, html: {AgenticAssistantPlatformVeWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, @browser_security_headers
    plug :fetch_current_operator
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :admin_assistant_auth do
    plug AgenticAssistantPlatformVeWeb.Plugs.AdminAssistantAuth
  end

  scope "/api/admin-assistant", AgenticAssistantPlatformVeWeb do
    pipe_through :api
    post "/session", AdminAssistantSessionController, :create
    post "/session/renew", AdminAssistantSessionController, :renew
  end

  scope "/admin-assistant", AgenticAssistantPlatformVeWeb do
    get "/oauth/callback", AdminAssistantSessionController, :callback
    get "/frame/:integration_id", AdminAssistantFrameController, :show
  end

  scope "/api/admin-assistant", AgenticAssistantPlatformVeWeb do
    pipe_through [:api, :admin_assistant_auth]
    delete "/session", AdminAssistantSessionController, :delete
  end

  scope "/api/admin-assistant", AgenticAssistantPlatformVeWeb.Api do
    pipe_through [:api, :admin_assistant_auth]
    get "/session", AdminAssistantController, :status
    post "/conversations", AdminAssistantController, :create_conversation
    get "/conversations/:id", AdminAssistantController, :show
    post "/conversations/:id/turns", AdminAssistantController, :turn
    get "/runs/:id", AdminAssistantController, :run
    post "/runs/:id/cancel", AdminAssistantController, :cancel
    get "/approvals/:id", AdminAssistantController, :approval
    post "/approvals/:id/decision", AdminAssistantController, :decide
    post "/effects/:id/reconcile", AdminAssistantController, :reconcile
    get "/traces", AdminAssistantController, :traces
    get "/traces/:id", AdminAssistantController, :trace
    get "/traces/:id/content/:event_id", AdminAssistantController, :trace_content
  end

  pipeline :widget_frame do
    plug :accepts, ["html"]
    plug :put_secure_browser_headers, @widget_frame_security_headers
  end

  pipeline :widget_cors do
    plug AgenticAssistantPlatformVeWeb.Plugs.WidgetCors
  end

  pipeline :widget_auth do
    plug AgenticAssistantPlatformVeWeb.Plugs.WidgetAuth
  end

  pipeline :organization_widget_auth do
    plug AgenticAssistantPlatformVeWeb.Plugs.OrganizationWidgetAuth
  end

  pipeline :integration_catalog_events do
    plug AgenticAssistantPlatformVeWeb.Plugs.IntegrationAuth,
      scopes: ["integration:catalog:events"]

    plug AgenticAssistantPlatformVeWeb.Plugs.IntegrationTimestamp
  end

  pipeline :storefront_search do
    plug AgenticAssistantPlatformVeWeb.Plugs.IntegrationAuth,
      scopes: ["integration:catalog:read"],
      error_helper: AgenticAssistantPlatformVeWeb.Api.V1.Storefront.ErrorHelpers
  end

  pipeline :admin_authenticated do
    plug :require_owner_operator
  end

  pipeline :admin_redirect_authenticated do
    plug :redirect_if_owner_is_authenticated
  end

  scope "/", AgenticAssistantPlatformVeWeb do
    pipe_through :api

    get "/up", HealthController, :show
  end

  scope "/", AgenticAssistantPlatformVeWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  scope "/admin", AgenticAssistantPlatformVeWeb.Admin, as: :admin do
    pipe_through [:browser, :admin_redirect_authenticated]

    get "/login", SessionController, :new
    post "/login", SessionController, :create
  end

  scope "/admin", AgenticAssistantPlatformVeWeb.Admin, as: :admin do
    pipe_through [:browser, :admin_authenticated]

    delete "/logout", SessionController, :delete

    live_session :admin_global,
      on_mount: [{AgenticAssistantPlatformVeWeb.AdminAuth, :ensure_owner}] do
      live "/", OperationsLive.Index
      live "/tenants", TenantsLive.Index
      live "/organizations", OrganizationsLive.Index
      live "/organizations/:organization_id", OrganizationsLive.Show
      live "/analytics", AnalyticsLive.Index
      live "/economics", EconomicsLive.Index
      live "/runtime/models", Runtime.ModelsLive
      live "/agent-runs", AgentRunsLive.Index
      live "/agent-runs/:id", AgentRunsLive.Show
      live "/system/jobs", System.JobsLive
    end

    live_session :admin_tenant,
      on_mount: [
        {AgenticAssistantPlatformVeWeb.AdminAuth, :ensure_owner},
        {AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.OnMount, :default}
      ] do
      live "/tenants/:tenant_id", TenantWorkspace.OverviewLive, :overview
      live "/tenants/:tenant_id/conversations", ConversationsLive.Index, :conversations

      live "/tenants/:tenant_id/conversations/:session_id",
           ConversationsLive.Show,
           :conversation

      live "/tenants/:tenant_id/turns/:turn_id", TurnsLive.Show, :turn

      live "/tenants/:tenant_id/llm-operations",
           TenantWorkspace.LLMOperationsLive,
           :llm_operations

      live "/tenants/:tenant_id/knowledge/catalog",
           TenantWorkspace.Knowledge.CatalogLive.Index,
           :catalog

      live "/tenants/:tenant_id/knowledge/catalog/:product_id",
           TenantWorkspace.Knowledge.CatalogLive.Show,
           :catalog_product

      live "/tenants/:tenant_id/knowledge/rag",
           TenantWorkspace.Knowledge.RagLive,
           :rag

      live "/tenants/:tenant_id/integrations/connections",
           TenantWorkspace.Integrations.ConnectionsLive,
           :connections

      live "/tenants/:tenant_id/integrations/sync-runs",
           TenantWorkspace.Integrations.SyncRunsLive,
           :sync_runs

      live "/tenants/:tenant_id/settings", TenantWorkspace.SettingsLive, :settings
      live "/tenants/:tenant_id/settings/api-keys", TenantWorkspace.ApiKeysLive, :api_keys
    end

    get "/openrouter-models", LegacyRouteController, :models
    get "/jobs", LegacyRouteController, :jobs
    get "/tenants/:tenant_id/activity", LegacyRouteController, :activity
    get "/tenants/:tenant_id/chat-sessions/:session_id", LegacyRouteController, :session
    get "/tenants/:tenant_id/chat-turns/:turn_id", LegacyRouteController, :turn
    get "/tenants/:tenant_id/catalog", LegacyRouteController, :catalog
    get "/tenants/:tenant_id/catalog/:product_id", LegacyRouteController, :catalog_product
    get "/tenants/:tenant_id/rag", LegacyRouteController, :rag
    get "/tenants/:tenant_id/connections", LegacyRouteController, :connections
    get "/tenants/:tenant_id/sync-runs", LegacyRouteController, :sync_runs
    get "/tenants/:tenant_id/api-keys", LegacyRouteController, :api_keys
  end

  scope "/api/v1", AgenticAssistantPlatformVeWeb.Api.V1, as: :api_v1 do
    pipe_through :api

    get "/status", StatusController, :show
  end

  scope "/api/v1", AgenticAssistantPlatformVeWeb.Api.V1, as: :api_v1 do
    pipe_through [:api, :widget_cors]

    options "/widget/*path", Widget.PreflightController, :options
    options "/organization_widget/*path", Widget.PreflightController, :options
  end

  scope "/api/v1/widget", AgenticAssistantPlatformVeWeb.Api.V1, as: :api_v1_widget do
    pipe_through [:api, :widget_cors, :widget_auth]

    get "/config", Widget.ConfigController, :show
    post "/sessions", Widget.SessionController, :create
    get "/sessions/:session_id", Widget.SessionController, :show
    post "/sessions/:session_id/messages", Widget.MessageController, :create
    post "/sessions/:session_id/messages/stream", Widget.MessageStreamController, :create
    post "/sessions/:session_id/turns/stream", Widget.TurnStreamController, :create
    post "/sessions/:session_id/turns/:turn_id/cancel", Widget.TurnStreamController, :cancel
    post "/sessions/:session_id/turns/:turn_id/retry/stream", Widget.TurnStreamController, :retry
  end

  scope "/api/v1/organization_widget", AgenticAssistantPlatformVeWeb.Api.V1,
    as: :api_v1_organization_widget do
    pipe_through [:api, :widget_cors, :organization_widget_auth]

    get "/config", OrganizationWidget.ConfigController, :show
    post "/sessions", OrganizationWidget.SessionController, :create
    get "/sessions/:session_id", OrganizationWidget.SessionController, :show
    post "/sessions/:session_id/turns/stream", OrganizationWidget.TurnStreamController, :create

    post "/sessions/:session_id/turns/:turn_id/cancel",
         OrganizationWidget.TurnStreamController,
         :cancel

    post "/sessions/:session_id/turns/:turn_id/retry/stream",
         OrganizationWidget.TurnStreamController,
         :retry
  end

  scope "/api/v1/storefront", AgenticAssistantPlatformVeWeb.Api.V1.Storefront,
    as: :api_v1_storefront do
    pipe_through [:api, :storefront_search]

    post "/search", SearchController, :create
  end

  scope "/api/v1/integrations/catalog", AgenticAssistantPlatformVeWeb.Api.V1.Integrations,
    as: :api_v1_integrations_catalog do
    pipe_through [:api, :integration_catalog_events]

    post "/sync-request", CatalogController, :sync_request
    post "/product-updated", CatalogController, :product_updated
    post "/product-deleted", CatalogController, :product_deleted
  end

  scope "/widget/v1", AgenticAssistantPlatformVeWeb.Widget, as: :widget do
    pipe_through :widget_frame

    get "/embed.js", EmbedController, :show
    get "/frame", FrameController, :show
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:agentic_assistant_platform_ve, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: AgenticAssistantPlatformVeWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
