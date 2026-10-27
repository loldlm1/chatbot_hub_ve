defmodule AgenticAssistantPlatformVeWeb.Router do
  use AgenticAssistantPlatformVeWeb, :router

  @impl Plug
  def call(conn, _opts), do: AgenticAssistantPlatformVeWeb.HttpDispatch.call(__MODULE__, conn)

  pipeline :owner_browser do
    plug :accepts, ["html", "json"]

    plug :put_secure_browser_headers, %{
      "content-security-policy" => AgenticAssistantPlatformVeWeb.Plugs.OwnerBrowser.csp()
    }
  end

  pipeline :owner_session do
    plug :put_secure_browser_headers, %{
      "content-security-policy" => AgenticAssistantPlatformVeWeb.Plugs.OwnerBrowser.csp()
    }

    plug AgenticAssistantPlatformVeWeb.Plugs.OwnerBrowser
  end

  pipeline :owner_authenticated do
    plug AgenticAssistantPlatformVeWeb.Plugs.OwnerAuth
  end

  pipeline :owner_store do
    plug AgenticAssistantPlatformVeWeb.Plugs.OwnerScope
  end

  scope "/owner", AgenticAssistantPlatformVeWeb.Owner do
    pipe_through [:owner_browser, :owner_session]
    get "/login", SessionController, :new
    post "/login", SessionController, :create
  end

  scope "/owner", AgenticAssistantPlatformVeWeb.Owner do
    pipe_through [:owner_browser, :owner_session, :owner_authenticated]
    post "/logout", SessionController, :delete
    get "/stores", StoresController, :index
    post "/stores", StoresController, :create
  end

  scope "/owner/stores/:tenant_public_id", AgenticAssistantPlatformVeWeb.Owner do
    pipe_through [:owner_browser, :owner_session, :owner_authenticated, :owner_store]
    get "/setup", SetupController, :show
    post "/setup/metadata", SetupController, :metadata
    post "/setup/profile", SetupController, :profile
    post "/setup/organizations", SetupController, :organizations
    post "/setup/organization", SetupController, :organization
    post "/setup/origins", SetupController, :origins
    post "/setup/origins/:origin_id/disable", SetupController, :disable_origin
    get "/activity", ActivityController, :show
    get "/assistant", AssistantController, :show
    post "/keys", KeyController, :create
    post "/keys/:key_id/rotate", KeyController, :rotate
    post "/keys/:key_id/revoke", KeyController, :revoke
  end

  scope "/owner/stores/:tenant_public_id/preview", AgenticAssistantPlatformVeWeb.Owner do
    pipe_through [:owner_session, :owner_authenticated, :owner_store]
    post "/conversations", PreviewController, :create
    get "/conversations/:conversation_id", PreviewController, :show
    post "/conversations/:conversation_id/turns", PreviewController, :send_turn
    post "/conversations/:conversation_id/turns/:turn_id/cancel", PreviewController, :cancel
    post "/conversations/:conversation_id/turns/:turn_id/retry", PreviewController, :retry
    get "/conversations/:conversation_id/turns/:turn_id/events", PreviewEventController, :index
  end

  pipeline :chat do
    plug AgenticAssistantPlatformVeWeb.Plugs.ChatAuth
  end

  pipeline :chat_preflight do
    plug AgenticAssistantPlatformVeWeb.Plugs.ChatPreflight
  end

  scope "/api/v2/chat" do
    pipe_through :chat_preflight
    options "/conversations", AgenticAssistantPlatformVeWeb.HealthController, :show
    options "/conversations/:id", AgenticAssistantPlatformVeWeb.HealthController, :show
    options "/conversations/:id/turns", AgenticAssistantPlatformVeWeb.HealthController, :show

    options "/conversations/:id/turns/:turn_id/events",
            AgenticAssistantPlatformVeWeb.HealthController,
            :show

    options "/conversations/:id/turns/:turn_id/cancel",
            AgenticAssistantPlatformVeWeb.HealthController,
            :show

    options "/conversations/:id/turns/:turn_id/retry",
            AgenticAssistantPlatformVeWeb.HealthController,
            :show
  end

  scope "/api/v2/chat", AgenticAssistantPlatformVeWeb.Api.V2.Chat do
    pipe_through :chat
    post "/conversations", ConversationController, :create
    get "/conversations/:id", ConversationController, :show
    post "/conversations/:id/turns", TurnController, :create
    get "/conversations/:id/turns/:turn_id/events", EventController, :index
    post "/conversations/:id/turns/:turn_id/cancel", TurnController, :cancel
    post "/conversations/:id/turns/:turn_id/retry", TurnController, :retry
  end

  pipeline :api do
    plug :accepts, ["json"]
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

  scope "/", AgenticAssistantPlatformVeWeb do
    pipe_through :api
    get "/up", HealthController, :show
  end

  scope "/api/v1", AgenticAssistantPlatformVeWeb.Api.V1, as: :api_v1 do
    pipe_through :api
    get "/status", StatusController, :show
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
end
