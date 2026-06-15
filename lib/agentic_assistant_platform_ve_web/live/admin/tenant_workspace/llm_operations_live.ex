defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.LLMOperationsLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents
  import AgenticAssistantPlatformVeWeb.AdminAnalyticsComponents

  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Usage.Analytics
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)
    filters = Filters.default(Date.utc_today(), tenant_scope: tenant.id)

    {:ok,
     socket
     |> assign(:page_title, "LLM Operations")
     |> assign(:tenant, tenant)
     |> assign(:scope, scope)
     |> assign(:filters, filters)
     |> assign(:filter_errors, %{})
     |> assign(:filter_form, filter_form(filters))
     |> assign(:analytics, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {filters, errors} = parsed_filters(params, socket.assigns.tenant.id)

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:filter_errors, errors)
     |> assign(:filter_form, filter_form(filters))
     |> assign(:analytics, Analytics.tenant(socket.assigns.scope, filters))}
  end

  @impl true
  def handle_event("filter", %{"filters" => params}, socket) do
    {filters, _errors} = parsed_filters(params, socket.assigns.tenant.id)
    {:noreply, push_patch(socket, to: analytics_path(socket.assigns.tenant.id, filters))}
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
        title="LLM operations"
        subtitle={"#{@tenant.name} · scoped reliability, cost, tokens, routes, models, phases, and diagnoses"}
        back={~p"/admin/tenants/#{@tenant.id}"}
      >
        <:metadata :if={@analytics}>
          <.status value={@analytics.data_state} />
          <span class="text-base-content/60">
            Tenant scope is fixed by this workspace
          </span>
        </:metadata>
      </.page_header>

      <.analytics_workspace
        :if={@analytics}
        analytics={@analytics}
        filter_form={@filter_form}
        filter_errors={@filter_errors}
        reset_path={~p"/admin/tenants/#{@tenant.id}/llm-operations"}
        return_to={analytics_path(@tenant.id, @filters)}
        export_path={analytics_export_path(@tenant.id, @filters)}
      />
    </Layouts.app>
    """
  end

  defp parsed_filters(params, tenant_id) do
    case Filters.parse(params, tenant_scope: tenant_id) do
      {:ok, filters} -> {filters, %{}}
      {:error, filters, errors} -> {filters, errors}
    end
  end

  defp analytics_path(tenant_id, filters),
    do: ~p"/admin/tenants/#{tenant_id}/llm-operations?#{Filters.to_query_params(filters)}"

  defp analytics_export_path(tenant_id, filters),
    do: ~p"/admin/tenants/#{tenant_id}/exports/analytics?#{Filters.to_query_params(filters)}"
end
