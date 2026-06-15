defmodule AgenticAssistantPlatformVeWeb.Admin.AnalyticsLive.Index do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents
  import AgenticAssistantPlatformVeWeb.AdminAnalyticsComponents

  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Usage.Analytics
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Analytics")
     |> assign(:filters, Filters.default())
     |> assign(:filter_errors, %{})
     |> assign(:filter_form, filter_form(Filters.default()))
     |> assign(:analytics, nil)
     |> assign(:tenant_options, tenant_options())}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {filters, errors} = parsed_filters(params)

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:filter_errors, errors)
     |> assign(:filter_form, filter_form(filters))
     |> assign(:analytics, Analytics.global(filters))}
  end

  @impl true
  def handle_event("filter", %{"filters" => params}, socket) do
    {filters, _errors} = parsed_filters(params)
    {:noreply, push_patch(socket, to: analytics_path(filters))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      section={:admin}
    >
      <.page_header
        title="Analytics"
        subtitle="Cross-tenant quality, reliability, tokens, cost, and latency from bounded safe operational metadata"
      >
        <:metadata :if={@analytics}>
          <.status value={@analytics.data_state} />
          <span class="text-base-content/60">
            {@analytics.window.date_from} to {@analytics.window.date_to} UTC
          </span>
        </:metadata>
      </.page_header>

      <.analytics_workspace
        :if={@analytics}
        analytics={@analytics}
        filter_form={@filter_form}
        filter_errors={@filter_errors}
        reset_path={~p"/admin/analytics"}
        return_to={analytics_path(@filters)}
        tenant_options={@tenant_options}
      />
    </Layouts.app>
    """
  end

  defp parsed_filters(params) do
    case Filters.parse(params) do
      {:ok, filters} -> {filters, %{}}
      {:error, filters, errors} -> {filters, errors}
    end
  end

  defp analytics_path(filters), do: ~p"/admin/analytics?#{Filters.to_query_params(filters)}"

  defp tenant_options do
    [{"All tenants", ""}] ++
      Enum.map(Tenants.list_tenants(), fn tenant ->
        {"#{tenant.name} · #{tenant.public_id}", tenant.id}
      end)
  end
end
