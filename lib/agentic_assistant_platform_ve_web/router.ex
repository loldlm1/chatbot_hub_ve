defmodule AgenticAssistantPlatformVeWeb.Router do
  use AgenticAssistantPlatformVeWeb, :router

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
