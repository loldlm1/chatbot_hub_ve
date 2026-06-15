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
        subtitle="Cross-tenant health, recovery, cost, and durable-work signals without raw customer or provider content"
      >
        <:metadata :if={@overview}>
          <.status value={@overview.overall_health} label={health_label(@overview.overall_health)} />
          <span class="text-base-content/60">
            {format_window(@overview.window)}
          </span>
          <span class="text-base-content/60">
            Generated {format_datetime(@overview.generated_at)}
          </span>
        </:metadata>
        <:actions>
          <button type="button" class="btn btn-outline btn-sm" phx-click="refresh">
            <.icon name="hero-arrow-path" class="size-4" /> Refresh
          </button>
        </:actions>
      </.page_header>

      <.form for={@filter_form} phx-change="filter" phx-submit="filter">
        <.filter_bar
          id="operations-filters"
          title="Investigation filters"
          summary={filter_summary(@overview)}
        >
          <:actions>
            <.link navigate={~p"/admin"} class="btn btn-ghost btn-sm">Reset</.link>
          </:actions>
          <.input field={@filter_form[:from]} type="date" label="From" />
          <.input field={@filter_form[:to]} type="date" label="To" />
          <.input
            field={@filter_form[:health]}
            type="select"
            label="Tenant health"
            options={health_options()}
          />
          <.input
            field={@filter_form[:recovery]}
            type="select"
            label="Recovery"
            options={recovery_options()}
          />
          <.input
            field={@filter_form[:tenant]}
            type="select"
            label="Tenant"
            options={tenant_options(@overview)}
          />
        </.filter_bar>
      </.form>

      <.state_panel
        :if={map_size(@filter_errors) > 0}
        kind={:warning}
        title="Some filters were normalized"
        message={filter_error_message(@filter_errors)}
      />

      <.state_panel
        :if={@overview && @overview.data_state == :empty}
        kind={:empty}
        title="No operational data yet"
        message="Create a tenant and process activity before using the global investigation overview."
      >
        <:actions>
          <.link navigate={~p"/admin/tenants"} class="btn btn-primary btn-sm">Open tenants</.link>
        </:actions>
      </.state_panel>

      <.state_panel
        :if={@overview && @overview.data_state == :filtered_empty}
        kind={:empty}
        title="No tenants match these filters"
        message="Adjust health, recovery, tenant, or date filters. The global system still has operational data outside this selection."
      >
        <:actions>
          <.link navigate={~p"/admin"} class="btn btn-primary btn-sm">Reset filters</.link>
        </:actions>
      </.state_panel>

      <div
        :if={@overview && @overview.data_state not in [:empty, :filtered_empty]}
        class="space-y-5"
      >
        <div class="grid gap-4 xl:grid-cols-[minmax(0,0.9fr)_minmax(0,1.1fr)]">
          <section
            class={["rounded-lg border p-5", health_panel_class(@overview.overall_health)]}
            data-overall-health={@overview.overall_health}
            aria-labelledby="overall-health-title"
          >
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Current operational posture
            </p>
            <div class="mt-3 flex flex-wrap items-center gap-3">
              <.status
                value={@overview.overall_health}
                label={health_label(@overview.overall_health)}
              />
              <span class="text-sm text-base-content/65">
                {@overview.metrics.tenant_count} tenants in this investigation
              </span>
            </div>
            <h2 id="overall-health-title" class="mt-4 text-xl font-semibold">
              {health_headline(@overview)}
            </h2>
            <p class="mt-2 text-sm leading-6 text-base-content/70">
              {health_description(@overview)}
            </p>
            <dl class="mt-5 grid grid-cols-2 gap-3 text-sm">
              <div class="rounded-md border border-base-300/80 bg-base-100/70 p-3">
                <dt class="text-xs text-base-content/60">Critical tenants</dt>
                <dd class="mt-1 text-xl font-semibold">
                  {@overview.metrics.critical_tenant_count}
                </dd>
              </div>
              <div class="rounded-md border border-base-300/80 bg-base-100/70 p-3">
                <dt class="text-xs text-base-content/60">Need attention</dt>
                <dd class="mt-1 text-xl font-semibold">
                  {@overview.metrics.attention_tenant_count}
                </dd>
              </div>
              <div class="rounded-md border border-base-300/80 bg-base-100/70 p-3">
                <dt class="text-xs text-base-content/60">Healthy</dt>
                <dd class="mt-1 text-xl font-semibold">
                  {@overview.metrics.healthy_tenant_count}
                </dd>
              </div>
              <div class="rounded-md border border-base-300/80 bg-base-100/70 p-3">
                <dt class="text-xs text-base-content/60">Unknown</dt>
                <dd class="mt-1 text-xl font-semibold">
                  {@overview.metrics.unknown_tenant_count}
                </dd>
              </div>
            </dl>
          </section>

          <section
            class="rounded-lg border border-base-300 bg-base-100 p-5"
            aria-labelledby="priority-alerts-title"
          >
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
                  Investigate first
                </p>
                <h2 id="priority-alerts-title" class="mt-1 text-lg font-semibold">
                  Priority alerts
                </h2>
              </div>
              <span class="text-xs text-base-content/55">{length(@overview.alerts)} signals</span>
            </div>

            <ol class="mt-4 space-y-3">
              <li
                :for={alert <- @overview.alerts}
                class={["rounded-md border p-3", alert_class(alert.severity)]}
              >
                <div class="flex min-w-0 items-start gap-3">
                  <.icon name={alert_icon(alert.severity)} class="mt-0.5 size-5 shrink-0" />
                  <div class="min-w-0 flex-1">
                    <div class="flex flex-wrap items-center gap-2">
                      <h3 class="font-semibold">{alert.title}</h3>
                      <.status value={alert.severity} compact />
                    </div>
                    <p class="mt-1 text-sm leading-6 text-base-content/70">{alert.message}</p>
                    <.link
                      :if={alert_path(alert.target)}
                      navigate={alert_path(alert.target)}
                      class="mt-2 inline-flex min-h-9 items-center gap-1 text-sm font-semibold text-primary"
                    >
                      Investigate <.icon name="hero-arrow-right" class="size-4" />
                    </.link>
                  </div>
                </div>
              </li>
            </ol>
          </section>
        </div>

        <section aria-labelledby="tenant-health-title" data-operations-tenants>
          <div class="flex flex-col gap-2 sm:flex-row sm:items-end sm:justify-between">
            <div>
              <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
                Tenant priority
              </p>
              <h2 id="tenant-health-title" class="mt-1 text-lg font-semibold">Tenant health</h2>
              <p class="mt-1 text-sm text-base-content/65">
                Ranked by unrecovered sessions, failures, and tenant status.
              </p>
            </div>
            <span class="text-xs text-base-content/55">
              Showing {length(@overview.affected_tenants)} of {@overview.affected_tenant_count}
            </span>
          </div>

          <div class="mt-4 grid gap-3 md:hidden">
            <article
              :for={tenant <- @overview.affected_tenants}
              class="rounded-lg border border-base-300 bg-base-100 p-4"
              data-tenant-id={tenant.tenant_id}
            >
              <div class="flex min-w-0 items-start justify-between gap-3">
                <div class="min-w-0">
                  <h3 class="truncate font-semibold">{tenant.tenant_name}</h3>
                  <p class="admin-technical-value mt-1 truncate text-xs text-base-content/55">
                    {tenant.tenant_public_id}
                  </p>
                </div>
                <.status value={tenant.health} compact />
              </div>
              <dl class="mt-4 grid grid-cols-2 gap-x-4 gap-y-3 text-sm">
                <div>
                  <dt class="text-xs text-base-content/55">Failures</dt>
                  <dd class="mt-0.5 font-semibold">{tenant.failed_attempt_count}</dd>
                </div>
                <div>
                  <dt class="text-xs text-base-content/55">Recovery</dt>
                  <dd class="mt-0.5"><.status value={tenant.recovery} compact /></dd>
                </div>
                <div>
                  <dt class="text-xs text-base-content/55">Attempts</dt>
                  <dd class="mt-0.5 font-semibold">{tenant.attempt_count}</dd>
                </div>
                <div>
                  <dt class="text-xs text-base-content/55">Estimated cost</dt>
                  <dd class="mt-0.5 font-semibold">
                    {format_money_micros(tenant.estimated_cost_micros)}
                  </dd>
                </div>
              </dl>
              <.link
                navigate={~p"/admin/tenants/#{tenant.tenant_id}/llm-operations"}
                class="btn btn-outline btn-sm mt-4 w-full"
              >
                Open tenant operations
              </.link>
            </article>
          </div>

          <div class="mt-4 hidden overflow-x-auto rounded-lg border border-base-300 bg-base-100 md:block">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Tenant</th>
                  <th>Health</th>
                  <th>Recovery</th>
                  <th>Attempts</th>
                  <th>Failures</th>
                  <th>Estimated cost</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={tenant <- @overview.affected_tenants} data-tenant-id={tenant.tenant_id}>
                  <td>
                    <p class="font-semibold">{tenant.tenant_name}</p>
                    <p class="admin-technical-value text-xs text-base-content/55">
                      {tenant.tenant_public_id}
                    </p>
                  </td>
                  <td><.status value={tenant.health} compact /></td>
                  <td><.status value={tenant.recovery} compact /></td>
                  <td>{tenant.attempt_count}</td>
                  <td>{tenant.failed_attempt_count}</td>
                  <td>{format_money_micros(tenant.estimated_cost_micros)}</td>
                  <td class="text-right">
                    <.link
                      navigate={~p"/admin/tenants/#{tenant.tenant_id}/llm-operations"}
                      class="btn btn-ghost btn-sm"
                    >
                      Investigate
                    </.link>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <section aria-labelledby="window-metrics-title">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Selected window
            </p>
            <h2 id="window-metrics-title" class="mt-1 text-lg font-semibold">
              Compact operating metrics
            </h2>
          </div>
          <div class="mt-4 grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
            <.metric
              label="LLM attempts"
              value={format_integer(@overview.metrics.attempt_count)}
              detail={coverage_detail(@overview.coverage.tokens, "token")}
            />
            <.metric
              label="Failed attempts"
              value={format_integer(@overview.metrics.failed_attempt_count)}
              detail={"#{@overview.metrics.unrecovered_sessions} unrecovered sessions"}
              status={failure_metric_status(@overview.metrics)}
            />
            <.metric
              label="Recovered sessions"
              value={format_integer(@overview.metrics.recovered_sessions)}
              detail="Stored sessions with both failed and succeeded attempts"
            />
            <.metric
              label="Estimated LLM cost"
              value={format_money_micros(@overview.metrics.estimated_cost_micros)}
              detail={coverage_detail(@overview.coverage.provider_actual_cost, "actual-cost")}
            />
            <.metric
              label="Input tokens"
              value={format_integer(@overview.metrics.input_tokens)}
              detail="Stored attempt usage only"
            />
            <.metric
              label="Output tokens"
              value={format_integer(@overview.metrics.output_tokens)}
              detail="Stored attempt usage only"
            />
            <.metric
              label="Active durable jobs"
              value={format_integer(@overview.queue_state.active_count)}
              detail="Global queue state, independent of tenant filters"
              status={@overview.queue_state.state}
            />
            <.metric
              label="Queue failures"
              value={format_integer(@overview.queue_state.failure_count)}
              detail="Retryable, cancelled, and discarded jobs"
              status={@overview.queue_state.state}
            />
          </div>
        </section>

        <div class="grid gap-4 xl:grid-cols-2">
          <section
            class="rounded-lg border border-base-300 bg-base-100 p-4"
            aria-labelledby="recent-failures-title"
          >
            <div class="flex items-end justify-between gap-3">
              <div>
                <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
                  Bounded evidence
                </p>
                <h2 id="recent-failures-title" class="mt-1 font-semibold">
                  Recent failures and recoveries
                </h2>
              </div>
              <span class="text-xs text-base-content/55">Latest 10</span>
            </div>

            <ul :if={@overview.recent_events != []} class="mt-4 divide-y divide-base-300">
              <li :for={event <- @overview.recent_events} class="py-3 first:pt-0 last:pb-0">
                <div class="flex min-w-0 items-start justify-between gap-3">
                  <div class="min-w-0">
                    <p class="truncate text-sm font-semibold">{event.tenant_name}</p>
                    <p class="admin-technical-value mt-1 truncate text-xs text-base-content/55">
                      attempt {event.attempt_id} · {event.workflow_phase} · {event.model}
                    </p>
                    <p class="mt-1 text-xs text-base-content/60">
                      {event.error_type || "unknown failure"} · {format_datetime(event.inserted_at)}
                    </p>
                  </div>
                  <.status value={if event.recovered, do: "recovered", else: "failed"} compact />
                </div>
                <div :if={event.diagnosis} class="mt-3">
                  <.diagnosis diagnosis={event.diagnosis} compact />
                </div>
                <div class="mt-2 flex flex-wrap gap-3 text-sm">
                  <.link
                    navigate={~p"/admin/tenants/#{event.tenant_id}/attempts/#{event.attempt_id}"}
                    class="font-semibold text-primary"
                  >
                    Attempt audit
                  </.link>
                  <.link
                    navigate={
                      ~p"/admin/tenants/#{event.tenant_id}/conversations/#{event.session_public_id}"
                    }
                    class="font-semibold text-primary"
                  >
                    Conversation
                  </.link>
                </div>
              </li>
            </ul>

            <.state_panel
              :if={@overview.recent_events == []}
              kind={:empty}
              title="No failed attempts"
              message="No failed attempt snapshots were found in the selected window."
            />
          </section>

          <section
            class="rounded-lg border border-base-300 bg-base-100 p-4"
            aria-labelledby="trend-title"
          >
            <div class="flex items-end justify-between gap-3">
              <div>
                <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
                  UTC daily trend
                </p>
                <h2 id="trend-title" class="mt-1 font-semibold">Attempts and failures</h2>
              </div>
              <span class="text-xs text-base-content/55">{@overview.window.days} days</span>
            </div>

            <div :if={@overview.trends != []} class="mt-4 space-y-3">
              <div
                :for={row <- @overview.trends}
                class="grid grid-cols-[5.5rem_1fr_auto] items-center gap-3"
              >
                <time class="text-xs text-base-content/60">
                  {Calendar.strftime(row.date, "%b %d")}
                </time>
                <progress
                  class="progress progress-primary h-2 w-full"
                  value={row.attempt_count}
                  max={trend_max(@overview.trends)}
                  aria-label={"#{row.attempt_count} attempts on #{row.date}"}
                >
                </progress>
                <span class="min-w-16 text-right text-xs">
                  <strong>{row.attempt_count}</strong>
                  <span class="text-base-content/55">
                    {" / #{row.failed_attempt_count} failed"}
                  </span>
                </span>
              </div>
            </div>

            <.state_panel
              :if={@overview.trends == []}
              kind={:empty}
              title="No trend data"
              message="No attempt snapshots are available for the selected tenants and dates."
            />
          </section>
        </div>

        <section
          class="rounded-lg border border-base-300 bg-base-100 p-4"
          aria-labelledby="coverage-title"
        >
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Coverage and dependencies
            </p>
            <h2 id="coverage-title" class="mt-1 font-semibold">
              What this overview can prove
            </h2>
          </div>
          <div class="mt-4 grid gap-3 md:grid-cols-3">
            <article
              :for={dependency <- @overview.dependencies}
              class="rounded-md border border-base-300 bg-base-200/30 p-3"
            >
              <div class="flex items-center justify-between gap-3">
                <h3 class="text-sm font-semibold">{dependency.label}</h3>
                <.status value={dependency.state} compact />
              </div>
              <p class="mt-2 text-xs leading-5 text-base-content/65">{dependency.detail}</p>
            </article>
          </div>
          <p class="mt-4 text-xs leading-5 text-base-content/60">
            Attempt, token, and cost metrics cover stored snapshots from {Date.to_iso8601(
              @overview.window.from
            )} through {Date.to_iso8601(@overview.window.to)} UTC. Queue and embedding runtime signals are
            global and are not narrowed by tenant filters. Raw messages, prompts, credentials, and
            provider bodies are excluded.
          </p>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp filter_form(filters) do
    to_form(
      %{
        "from" => Date.to_iso8601(filters.date_from),
        "to" => Date.to_iso8601(filters.date_to),
        "health" => filters.health || "",
        "recovery" => filters.recovery || "",
        "tenant" => filters.tenant_id || ""
      },
      as: :filters
    )
  end

  defp operations_path(filters), do: ~p"/admin?#{Filters.to_query_params(filters)}"

  defp health_options do
    [
      {"All health states", ""},
      {"Critical", "critical"},
      {"Needs attention", "attention"},
      {"Healthy", "healthy"},
      {"Unknown", "unknown"}
    ]
  end

  defp recovery_options do
    [
      {"All recovery states", ""},
      {"Recovered", "recovered"},
      {"Unrecovered", "unrecovered"},
      {"Mixed", "mixed"},
      {"No failures", "no_failures"}
    ]
  end

  defp tenant_options(nil), do: [{"All tenants", ""}]

  defp tenant_options(overview) do
    [{"All tenants", ""}] ++
      Enum.map(overview.filter_options.tenants, fn tenant ->
        {"#{tenant.name} · #{tenant.public_id}", tenant.id}
      end)
  end

  defp filter_summary(nil), do: "Loading bounded operational evidence"

  defp filter_summary(overview) do
    "#{format_window(overview.window)} · #{overview.affected_tenant_count} matching tenants"
  end

  defp format_window(window) do
    "#{Date.to_iso8601(window.from)} to #{Date.to_iso8601(window.to)} · #{window.days} days · UTC"
  end

  defp filter_error_message(errors) do
    errors
    |> Enum.sort_by(fn {field, _messages} -> field end)
    |> Enum.map_join("; ", fn {field, messages} ->
      "#{field |> Atom.to_string() |> String.replace("_", " ")} #{Enum.join(messages, ", ")}"
    end)
  end

  defp health_label(:critical), do: "Critical"
  defp health_label(:attention), do: "Needs attention"
  defp health_label(:healthy), do: "Healthy"
  defp health_label(_health), do: "Unknown"

  defp health_headline(%{overall_health: :critical}), do: "Immediate investigation is required"

  defp health_headline(%{overall_health: :attention}),
    do: "Recovery and queue signals need review"

  defp health_headline(%{overall_health: :healthy}), do: "Monitored operations are healthy"
  defp health_headline(_overview), do: "Operational health is not yet established"

  defp health_description(overview) do
    "#{overview.metrics.failed_attempt_count} failed attempts, " <>
      "#{overview.metrics.recovered_sessions} recovered sessions, and " <>
      "#{overview.queue_state.failure_count} queue failures are recorded for the current view."
  end

  defp health_panel_class(:critical), do: "border-error/45 bg-error/10"
  defp health_panel_class(:attention), do: "border-warning/45 bg-warning/10"
  defp health_panel_class(:healthy), do: "border-success/35 bg-success/10"
  defp health_panel_class(_health), do: "border-base-300 bg-base-100"

  defp alert_class(:failed), do: "border-error/35 bg-error/5"
  defp alert_class(:warning), do: "border-warning/40 bg-warning/5"
  defp alert_class(:healthy), do: "border-success/35 bg-success/5"
  defp alert_class(_severity), do: "border-info/35 bg-info/5"

  defp alert_icon(:failed), do: "hero-x-circle"
  defp alert_icon(:warning), do: "hero-exclamation-triangle"
  defp alert_icon(:healthy), do: "hero-check-circle"
  defp alert_icon(_severity), do: "hero-information-circle"

  defp alert_path(nil), do: nil
  defp alert_path(%{type: :jobs}), do: ~p"/admin/system/jobs"
  defp alert_path(%{type: :economics}), do: ~p"/admin/economics"

  defp alert_path(%{type: :tenant_llm_operations, tenant_id: tenant_id}),
    do: ~p"/admin/tenants/#{tenant_id}/llm-operations"

  defp coverage_detail(coverage, label) do
    "#{coverage.covered_attempts}/#{coverage.total_attempts} attempts have #{label} coverage"
  end

  defp failure_metric_status(%{unrecovered_sessions: count}) when count > 0, do: "failed"
  defp failure_metric_status(%{failed_attempt_count: count}) when count > 0, do: "warning"
  defp failure_metric_status(_metrics), do: "healthy"

  defp trend_max(rows) do
    rows
    |> Enum.map(& &1.attempt_count)
    |> Enum.max(fn -> 1 end)
    |> max(1)
  end

  defp format_integer(value) when is_integer(value),
    do: value |> Integer.to_string() |> add_thousands_separators()

  defp format_integer(value), do: to_string(value || 0)

  defp add_thousands_separators(value) do
    value
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end
end
