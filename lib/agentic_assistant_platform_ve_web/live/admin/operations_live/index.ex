defmodule AgenticAssistantPlatformVeWeb.Admin.OperationsLive.Index do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Operations Overview")
     |> assign(:filter_errors, %{})
     |> assign(:filters, Filters.default())
     |> assign(:filter_form, filter_form(Filters.default()))
     |> assign(:overview, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {filters, errors} =
      case Filters.parse(params) do
        {:ok, filters} -> {filters, %{}}
        {:error, filters, errors} -> {filters, errors}
      end

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:filter_errors, errors)
     |> assign(:filter_form, filter_form(filters))
     |> assign(:overview, AdminOperations.operations_overview(filters))}
  end

  @impl true
  def handle_event("filter", %{"filters" => params}, socket) do
    filters =
      case Filters.parse(params) do
        {:ok, filters} -> filters
        {:error, filters, _errors} -> filters
      end

    {:noreply, push_patch(socket, to: operations_path(filters))}
  end

  def handle_event("refresh", _params, socket) do
    {:noreply,
     assign(socket, :overview, AdminOperations.operations_overview(socket.assigns.filters))}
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
        title="Operations overview"
        subtitle="Native execution, durable queues, retention and catalog health"
      />
      <div :if={@overview} class="space-y-6" data-operations-overview>
        <p>
          Generated {format_datetime(@overview.generated_at)} ·
          <.status value={@overview.overall_health} />
        </p>
        <div class="grid gap-3 sm:grid-cols-3">
          <.metric label="Tenants in selected health cohort" value={@overview.tenant_count} />
          <.metric label="Global active jobs" value={@overview.queue_state.active_count} />
          <.metric label="Global failed jobs" value={@overview.queue_state.failure_count} />
        </div>
        <.form for={@filter_form} phx-submit="filter" id="operations-filters">
          <div class="grid gap-3 sm:grid-cols-4">
            <.input field={@filter_form[:from]} type="date" label="From UTC" />
            <.input field={@filter_form[:to]} type="date" label="To UTC (at most 31 days)" />
            <.input
              field={@filter_form[:tenant]}
              type="select"
              label="Tenant"
              options={[{"All", ""}] ++ Enum.map(@overview.filter_options.tenants, &{&1.name, &1.id})}
            />
            <.input
              field={@filter_form[:health]}
              type="select"
              label="Tenant health"
              options={[{"All", ""}] ++ Enum.map(Filters.health_values(), &{&1, &1})}
            />
          </div>
          <button class="btn btn-primary btn-sm" type="submit">Apply filters</button>
          <button class="btn btn-ghost btn-sm" type="button" phx-click="refresh">Refresh</button>
          <p :if={@filter_errors != %{}} role="alert">
            Invalid filters. Showing the bounded default window.
          </p>
        </.form>
        <p>
          Dispatch totals and tenants use the selected date, tenant and health filters. Missing provider observations stay unavailable.
        </p>
        <div class="grid gap-3 sm:grid-cols-3">
          <.metric label="Actual native sends" value={@overview.analytics.summary.dispatch_count} />
          <.metric label="Failed sends" value={@overview.analytics.summary.failed_dispatches} />
          <.metric
            label="Known cost subtotal"
            value={format_money_micros(@overview.analytics.summary.provider_actual_cost_micros)}
          />
        </div>
        <section class="overflow-x-auto">
          <h2 class="font-semibold">Tenants</h2>
          <table class="table">
            <thead>
              <tr>
                <th>Tenant</th>
                <th>Health</th>
                <th>Sends</th>
                <th>Failed</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={tenant <- @overview.tenants}>
                <td><.link navigate={~p"/admin/tenants/#{tenant.id}"}>{tenant.name}</.link></td>
                <td><.status value={tenant.health} /></td>
                <td>{tenant.sends}</td>
                <td>{tenant.failed}</td>
              </tr>
            </tbody>
          </table>
        </section>
        <section>
          <h2 class="font-semibold">Retention backlog</h2>
          <p :for={{kind, count} <- @overview.retention_backlog}>
            {Phoenix.Naming.humanize(kind)}: {count}
          </p>
        </section>
        <section>
          <h2 class="font-semibold">Embedding runtime</h2>
          <pre class="whitespace-pre-wrap">{inspect(@overview.embedding_runtime)}</pre>
        </section>
        <.link navigate={~p"/admin/analytics"} class="btn btn-outline btn-sm">Native analytics</.link>
        <.link navigate={~p"/admin/system/jobs"} class="btn btn-outline btn-sm">Durable jobs</.link>
      </div>
    </Layouts.app>
    """
  end

  defp filter_form(filters), do: to_form(Filters.to_query_params(filters), as: :filters)
  defp operations_path(filters), do: ~p"/admin?#{Filters.to_query_params(filters)}"
end
