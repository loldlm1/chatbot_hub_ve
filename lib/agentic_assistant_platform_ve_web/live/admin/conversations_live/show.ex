defmodule AgenticAssistantPlatformVeWeb.Admin.ConversationsLive.Show do
  use AgenticAssistantPlatformVeWeb, :live_view
  import AgenticAssistantPlatformVeWeb.AdminComponents
  import AgenticAssistantPlatformVeWeb.NativeDiagnosticsComponents
  alias AgenticAssistantPlatformVe.{AdminOperations, Tenants}
  alias AgenticAssistantPlatformVe.AdminOperations.ReturnPath

  @impl true
  def mount(%{"tenant_id" => tenant_id, "session_id" => id} = params, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    case AdminOperations.session_workspace(Tenants.scope_for_tenant(tenant), id) do
      {:ok, audit} ->
        return_to = ReturnPath.session(tenant.id, params["return_to"])

        {:ok,
         socket
         |> assign(:page_title, "Conversation")
         |> assign(:tenant, tenant)
         |> assign(:audit, audit)
         |> assign(:return_to, return_to)}

      {:error, :not_found} ->
        raise Ecto.NoResultsError, queryable: AgenticAssistantPlatformVe.Chat.Session
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      tenant_workspace={@tenant_workspace}
      section={:admin}
    >
      <.page_header title="Conversation" subtitle={@audit.session.id} back={@return_to} />
      <section data-conversation-workspace={@audit.session.id}>
        <p>Status: {@audit.session.status}</p>
        <.diagnostics audit={@audit} tenant_id={@tenant.id} />
        <h2 class="font-semibold mt-6">Turns</h2>
        <ul>
          <li :for={turn <- @audit.turns}>
            <.link navigate={~p"/admin/tenants/#{@tenant.id}/turns/#{turn.id}"}>
              {turn.id} · {turn.status}
            </.link>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end
end
