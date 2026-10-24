defmodule AgenticAssistantPlatformVeWeb.Admin.Runtime.ModelsLive do
  use AgenticAssistantPlatformVeWeb, :live_view
  import AgenticAssistantPlatformVeWeb.AdminComponents
  alias AgenticAssistantPlatformVeWeb.Admin.Runtime.ProviderConnectionsUI

  @impl true
  def mount(_params, session, socket) do
    {:ok,
     socket
     |> ProviderConnectionsUI.initialize(session)
     |> assign(:page_title, "Provider connections")}
  end

  @impl true
  def handle_event("provider:" <> event, params, socket),
    do: ProviderConnectionsUI.event(event, params, socket)

  @impl true
  def handle_info(message, socket), do: ProviderConnectionsUI.info(message, socket)

  @impl true
  def terminate(_reason, socket), do: ProviderConnectionsUI.teardown(socket)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      section={:admin}
    >
      <.admin_header
        title="Provider connections"
        subtitle="Scoped accounts, model verification and fallback allowance"
      />
      <AgenticAssistantPlatformVeWeb.Admin.Runtime.ProviderConnectionsUI.panel
        provider_scope={@provider_scope}
        provider_transport_ready={@provider_transport_ready}
        provider_scopes={@provider_scopes}
        provider_connections={@provider_connections}
        provider_authorize_url={@provider_authorize_url}
        provider_allowance={@provider_allowance}
        provider_drafts={@provider_drafts}
        provider_poll_expired={@provider_poll_expired}
      />
    </Layouts.app>
    """
  end
end
