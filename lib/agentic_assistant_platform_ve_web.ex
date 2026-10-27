defmodule AgenticAssistantPlatformVeWeb do
  @moduledoc "Shared macros for the headless Phoenix HTTP boundary."

  def static_paths, do: []

  def router do
    quote do
      use Phoenix.Router, helpers: false
      import Plug.Conn
      import Phoenix.Controller
    end
  end

  def controller do
    quote do
      use Phoenix.Controller, formats: [:json]
      import Plug.Conn
      unquote(verified_routes())
    end
  end

  def owner_controller do
    quote do
      use Phoenix.Controller, formats: [:html, :json]
      import Plug.Conn
      plug :put_view, html: AgenticAssistantPlatformVeWeb.OwnerHTML
      plug :put_layout, html: {AgenticAssistantPlatformVeWeb.OwnerHTML, :layout}
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: AgenticAssistantPlatformVeWeb.Endpoint,
        router: AgenticAssistantPlatformVeWeb.Router,
        statics: AgenticAssistantPlatformVeWeb.static_paths()
    end
  end

  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
