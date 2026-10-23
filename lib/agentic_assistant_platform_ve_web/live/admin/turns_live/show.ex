defmodule AgenticAssistantPlatformVeWeb.Admin.TurnsLive.Show do
  use AgenticAssistantPlatformVeWeb, :live_view
  import AgenticAssistantPlatformVeWeb.AdminComponents
  import AgenticAssistantPlatformVeWeb.NativeDiagnosticsComponents
  alias AgenticAssistantPlatformVe.{AdminOperations, Tenants}
  alias AgenticAssistantPlatformVe.AdminOperations.ReturnPath

  @impl true
  def mount(%{"tenant_id" => tenant_id, "turn_id" => id} = params, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    case AdminOperations.turn_workspace(Tenants.scope_for_tenant(tenant), id) do
      {:ok, audit} ->
        return_to = ReturnPath.turn(tenant.id, audit.session.id, params["return_to"])

        {:ok,
         socket
         |> assign(:page_title, "Turn")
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
      <.page_header title="Turn" subtitle={@audit.session.id} back={@return_to} />
      <section data-turn-workspace={@audit.turn.id}>
        <p>Status: {@audit.turn.status}</p>
        <.diagnostics audit={@audit} tenant_id={@tenant.id} />
      </section>
    </Layouts.app>
    """
  end
end
