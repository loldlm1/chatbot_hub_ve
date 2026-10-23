defmodule AgenticAssistantPlatformVeWeb.AdminAnalyticsComponents do
  use AgenticAssistantPlatformVeWeb, :html
  import AgenticAssistantPlatformVeWeb.AdminComponents
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  attr :analytics, :map, required: true
  attr :filter_form, :any, required: true
  attr :filter_errors, :map, default: %{}
  attr :reset_path, :string, required: true
  attr :tenant_options, :list, default: []
  attr :return_to, :string, required: true

  def analytics_workspace(assigns) do
    ~H"""
    <div class="space-y-6" data-analytics-workspace={@analytics.scope}>
      <.form for={@filter_form} phx-submit="filter" id="native-analytics-filters">
        <div class="grid gap-3 sm:grid-cols-3">
          <.input field={@filter_form[:from]} type="date" label="From (UTC)" />
          <.input field={@filter_form[:to]} type="date" label="To (UTC, at most 31 days)" />
          <.input
            :if={@tenant_options != []}
            field={@filter_form[:tenant]}
            type="select"
            label="Tenant"
            options={@tenant_options}
          />
          <.input field={@filter_form[:model]} label="Model" />
          <.input field={@filter_form[:provider]} label="Provider" />
          <.input field={@filter_form[:profile]} label="Profile" />
          <.input field={@filter_form[:purpose]} label="Purpose" />
          <.input
            field={@filter_form[:outcome]}
            type="select"
            label="Dispatch outcome"
            options={[{"All", ""}] ++ Enum.map(Filters.outcomes(), &{&1, &1})}
          />
        </div>
        <p :if={@filter_errors != %{}} role="alert">{filter_error_message(@filter_errors)}</p>
        <button class="btn btn-primary btn-sm" type="submit">Apply filters</button>
        <.link navigate={@reset_path} class="btn btn-ghost btn-sm">Reset</.link>
      </.form>
      <p class="text-sm text-base-content/70">
        Actual provider sends. Token and cost totals include known observations only; coverage shows missing data. Latency is measured by this platform. No private content is loaded.
      </p>
      <div class="grid gap-3 sm:grid-cols-3">
        <.metric label="Actual sends" value={@analytics.summary.dispatch_count} />
        <.metric label="Failed sends" value={@analytics.summary.failed_dispatches} />
        <.metric
          label="Completed turns with selected sends"
          value={@analytics.summary.completed_turns}
        />
        <.metric label="Provider retries" value={@analytics.summary.retries} />
        <.metric label="Unresolved accounting" value={@analytics.summary.unresolved_accounting} />
        <.metric
          label="Known cost subtotal"
          value={format_money_micros(@analytics.summary.provider_actual_cost_micros)}
        />
        <.metric label="Known input tokens" value={@analytics.summary.input_tokens || "Unavailable"} />
        <.metric
          label="Known output tokens"
          value={@analytics.summary.output_tokens || "Unavailable"}
        />
        <.metric
          label="Dispatch latency p50 / p95 (ms)"
          value={"#{@analytics.summary.latency_p50_ms || "—"} / #{@analytics.summary.latency_p95_ms || "—"}"}
        />
      </div>
      <p>
        Coverage: input {@analytics.coverage.input_dispatches}/{@analytics.coverage.dispatch_count}; output {@analytics.coverage.output_dispatches}/{@analytics.coverage.dispatch_count}; cost {@analytics.coverage.cost_dispatches}/{@analytics.coverage.dispatch_count}; latency {@analytics.coverage.latency_dispatches}/{@analytics.coverage.dispatch_count}.
      </p>
      <section :for={{dimension, rows} <- @analytics.dimensions} class="overflow-x-auto">
        <h2 class="font-semibold">{Phoenix.Naming.humanize(dimension)}</h2>
        <table class="table">
          <thead>
            <tr>
              <th>Value</th>
              <th>Sends</th>
              <th>Known cost subtotal</th>
              <th>Cost coverage</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- rows}>
              <td>{row.value || "Pending"}</td>
              <td>{row.dispatch_count}</td>
              <td>{format_money_micros(row.provider_actual_cost_micros)}</td>
              <td>{row.cost_dispatches}/{row.dispatch_count}</td>
            </tr>
          </tbody>
        </table>
      </section>
      <section>
        <h2 class="font-semibold">Recent failed sends</h2>
        <ul class="space-y-2">
          <li :for={issue <- @analytics.recent_issues}>
            <.link
              :if={issue.tenant_id && issue.turn_public_id}
              navigate={~p"/admin/tenants/#{issue.tenant_id}/turns/#{issue.turn_public_id}"}
            >
              {issue.outcome} · {issue.provider} · {issue.model}
            </.link>
            <span :if={is_nil(issue.tenant_id) || is_nil(issue.turn_public_id)}>
              {issue.outcome} · {issue.provider} · {issue.model}
            </span>
            <span class="text-xs">{"· #{issue.accounting_status} · #{issue.sent_at}"}</span>
          </li>
        </ul>
      </section>
    </div>
    """
  end

  def filter_form(filters),
    do: Phoenix.Component.to_form(Filters.to_query_params(filters), as: :filters)

  def filter_error_message(errors),
    do:
      errors
      |> Enum.flat_map(fn {key, values} -> Enum.map(values, &"#{key}: #{&1}") end)
      |> Enum.join("; ")
end
