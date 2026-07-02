defmodule AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.TenantLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.Components
  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Tenants

  @surface "storefront"
  @environment "development"
  @rollout_scope "default"

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    {:ok,
     socket
     |> assign(:page_title, "Agentic workflows")
     |> assign(:tenant, tenant)
     |> assign(:scope, scope)
     |> assign(:owner_label, "#{tenant.name} storefront")
     |> assign(:owner_path, ~p"/admin/tenants/#{tenant.id}/workflows")
     |> assign(:surface, @surface)
     |> assign(:environment, @environment)
     |> assign(:rollout_scope, @rollout_scope)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, load_builder(socket, params)}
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
      <.page_header
        title="Agentic workflows"
        subtitle={"#{@tenant.name} · storefront workflow definitions, immutable versions, and assignments"}
        back={~p"/admin/tenants/#{@tenant.id}"}
      >
        <:metadata>
          <.status value={@tenant.status} compact />
          <span class="text-base-content/60">
            Tenant scope is fixed by this workspace
          </span>
        </:metadata>
      </.page_header>

      <div class="mt-6 space-y-6">
        <.assignment_summary
          owner_label={@owner_label}
          surface={@surface}
          environment={@environment}
          rollout_scope={@rollout_scope}
          assignment={@active_assignment}
          assignment_error={@assignment_error}
        />

        <.builder_metrics
          workflow_count={length(@workflows)}
          version_count={length(@versions)}
          valid_version_count={@valid_version_count}
          active_assignment?={not is_nil(@active_assignment)}
        />

        <div class="grid gap-6 xl:grid-cols-[minmax(18rem,0.8fr)_minmax(22rem,1fr)_minmax(22rem,1fr)]">
          <.workflow_list
            workflows={@workflows}
            selected_workflow={@selected_workflow}
            owner_path={@owner_path}
          />
          <.version_list
            versions={@versions}
            selected_version={@selected_version}
            selected_workflow={@selected_workflow}
            owner_path={@owner_path}
          />
          <.version_summary version={@selected_version} />
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp load_builder(socket, params) do
    workflows = AgenticWorkflows.list_workflows(socket.assigns.scope)
    selected_workflow = selected_workflow(workflows, params["workflow"])
    versions = versions(socket.assigns.scope, selected_workflow)
    selected_version = selected_version(versions, params["version"])
    {active_assignment, assignment_error} = active_assignment(socket.assigns.scope)

    socket
    |> assign(:workflows, workflows)
    |> assign(:selected_workflow, selected_workflow)
    |> assign(:versions, versions)
    |> assign(:selected_version, selected_version)
    |> assign(:valid_version_count, Enum.count(versions, &(&1.validation_status == "valid")))
    |> assign(:active_assignment, active_assignment)
    |> assign(:assignment_error, assignment_error)
  end

  defp selected_workflow([], _public_id), do: nil

  defp selected_workflow(workflows, public_id) when is_binary(public_id) and public_id != "" do
    Enum.find(workflows, &(&1.public_id == public_id)) || List.first(workflows)
  end

  defp selected_workflow(workflows, _public_id), do: List.first(workflows)

  defp versions(_scope, nil), do: []
  defp versions(scope, workflow), do: AgenticWorkflows.list_versions(scope, workflow)

  defp selected_version([], _public_id), do: nil

  defp selected_version(versions, public_id) when is_binary(public_id) and public_id != "" do
    Enum.find(versions, &(&1.public_id == public_id)) || List.first(versions)
  end

  defp selected_version(versions, _public_id), do: List.first(versions)

  defp active_assignment(scope) do
    case AgenticWorkflows.active_assignment_summary(scope, @surface, @environment,
           rollout_scope: @rollout_scope
         ) do
      {:ok, assignment} -> {assignment, nil}
      {:error, reason} -> {nil, reason}
    end
  end
end
