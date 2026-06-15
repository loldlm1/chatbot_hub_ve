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
  attr :export_path, :string, default: nil

  def analytics_workspace(assigns) do
    ~H"""
    <div class="space-y-5" data-analytics-workspace={@analytics.scope}>
      <.form for={@filter_form} phx-change="filter" phx-submit="filter">
        <.filter_bar
          id={"#{@analytics.scope}-analytics-filters"}
          title="Analytics filters"
          summary={window_label(@analytics.window)}
        >
          <:actions>
            <a
              :if={@export_path}
              href={@export_path}
              download
              class="btn btn-outline btn-sm"
            >
              <.icon name="hero-arrow-down-tray" class="size-4" /> Export aggregate CSV
            </a>
            <.link navigate={@reset_path} class="btn btn-ghost btn-sm">Reset</.link>
          </:actions>
          <.input field={@filter_form[:from]} type="date" label="From" />
          <.input field={@filter_form[:to]} type="date" label="To" />
          <.input
            :if={@tenant_options != []}
            field={@filter_form[:tenant]}
            type="select"
            label="Tenant"
            options={@tenant_options}
          />
          <.input field={@filter_form[:phase]} label="Workflow phase" />
          <.input field={@filter_form[:model]} label="Model" />
          <.input field={@filter_form[:route]} label="Route" />
          <.input
            field={@filter_form[:outcome]}
            type="select"
            label="Attempt outcome"
            options={outcome_options()}
          />
          <.input
            field={@filter_form[:diagnosis]}
            type="select"
            label="Diagnosis"
            options={diagnosis_options()}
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
        :if={@analytics.data_state == :empty}
        kind={:empty}
        title="No LLM analytics yet"
        message="Process a widget turn with an LLM attempt to establish reliability, token, cost, and latency coverage."
      />

      <.state_panel
        :if={@analytics.data_state == :filtered_empty}
        kind={:empty}
        title="No analytics match these filters"
        message="Adjust the date, phase, model, route, outcome, or diagnosis filters. The selected scope may contain activity outside this view."
      />

      <div :if={@analytics.data_state == :ready} class="space-y-5">
        <section aria-labelledby="analytics-summary-title">
          <div class="mb-3">
            <h2 id="analytics-summary-title" class="text-lg font-semibold">Reliability summary</h2>
            <p class="mt-1 text-sm text-base-content/65">
              Percentages show their denominator and use attempt cohorts inside the selected UTC window.
            </p>
          </div>
          <div class="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
            <.metric
              label="First-pass success"
              value={format_percent(@analytics.summary.first_pass_success_percent)}
              detail={"#{@analytics.summary.first_pass_success_count} of #{@analytics.summary.message_cohort_count} message cohorts"}
              status="healthy"
            />
            <.metric
              label="Recovered success"
              value={format_percent(@analytics.summary.recovered_success_percent)}
              detail={"#{@analytics.summary.recovered_success_count} of #{recovery_denominator(@analytics.summary)} first-pass failures"}
              status="recovered"
            />
            <.metric
              label="Terminal failures"
              value={@analytics.summary.terminal_failure_count}
              detail={"Message cohorts without a later success · #{@analytics.window.days}-day window"}
              status={failure_status(@analytics.summary.terminal_failure_count)}
            />
            <.metric
              label="Ordered-route fallback"
              value={@analytics.summary.fallback_attempt_count}
              detail={"Attempts using a later route candidate · #{@analytics.summary.attempt_count} attempts"}
            />
            <.metric
              label="Tokens"
              value={
                format_integer(
                  Decimal.add(@analytics.summary.input_tokens, @analytics.summary.output_tokens)
                )
              }
              detail={"Input #{format_integer(@analytics.summary.input_tokens)} · output #{format_integer(@analytics.summary.output_tokens)}"}
            />
            <.metric
              label="Provider actual cost"
              value={format_decimal_money(@analytics.summary.provider_actual_cost_micros)}
              detail={"USD-equivalent stored micros · #{@analytics.window.days}-day window"}
            />
            <.metric
              label="Wall latency p50 / p95"
              value={
                format_latency_pair(@analytics.summary.wall_p50_ms, @analytics.summary.wall_p95_ms)
              }
              detail="End-to-end Platform attempt time · milliseconds"
            />
            <.metric
              label="Provider latency p50 / p95"
              value={
                format_latency_pair(
                  @analytics.summary.provider_p50_ms,
                  @analytics.summary.provider_p95_ms
                )
              }
              detail="Provider-reported time · milliseconds · partial when absent"
            />
          </div>
        </section>

        <section
          class="rounded-lg border border-base-300 bg-base-100 p-4"
          aria-labelledby="trend-title"
        >
          <div class="mb-3">
            <h2 id="trend-title" class="font-semibold">Daily trend</h2>
            <p class="text-xs text-base-content/60">
              Attempt outcomes, tokens, and cost by UTC date. Empty dates remain visible.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Date</th>
                  <th>Attempts</th>
                  <th>Succeeded</th>
                  <th>Failed</th>
                  <th>Tokens</th>
                  <th>Estimated cost</th>
                  <th>Provider cost</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={row <- @analytics.trends}>
                  <td>{row.date}</td>
                  <td>{row.attempts}</td>
                  <td>{row.succeeded}</td>
                  <td>{row.failed}</td>
                  <td>{format_integer(Decimal.add(row.input_tokens, row.output_tokens))}</td>
                  <td>{format_decimal_money(row.estimated_cost_micros)}</td>
                  <td>{format_decimal_money(row.provider_actual_cost_micros)}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <div class="grid gap-4 xl:grid-cols-2">
          <.dimension_table
            :if={@analytics.dimensions.tenants != []}
            title="Tenants"
            rows={@analytics.dimensions.tenants}
            unit="Tenant"
          />
          <.dimension_table title="Workflow phases" rows={@analytics.dimensions.phases} unit="Phase" />
          <.dimension_table title="Models" rows={@analytics.dimensions.models} unit="Model" />
          <.dimension_table title="Routes" rows={@analytics.dimensions.routes} unit="Route" />
          <.dimension_table title="Outcomes" rows={@analytics.dimensions.outcomes} unit="Outcome" />
          <.dimension_table
            title="Diagnoses"
            rows={@analytics.dimensions.diagnoses}
            unit="Diagnosis"
          />
        </div>

        <section
          class="rounded-lg border border-base-300 bg-base-100 p-4"
          aria-labelledby="coverage-title"
        >
          <div class="mb-3">
            <h2 id="coverage-title" class="font-semibold">Coverage and earliest reliable dates</h2>
            <p class="text-xs text-base-content/60">
              Missing attribution is reported as partial or unavailable. It is never inferred from unrelated fields.
            </p>
          </div>
          <div class="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
            <article
              :for={row <- @analytics.coverage}
              class="rounded-md border border-base-300 bg-base-200/25 p-3"
              data-coverage={row.key}
            >
              <div class="flex items-start justify-between gap-3">
                <h3 class="text-sm font-semibold">{row.label}</h3>
                <.status value={row.state} compact />
              </div>
              <p class="mt-2 text-xs text-base-content/65">
                {row.covered} of {row.total} attempts · reliable from {row.earliest_reliable_date}
              </p>
              <p class="mt-2 text-xs leading-5 text-base-content/60">{row.detail}</p>
            </article>
          </div>
        </section>

        <section
          class="rounded-lg border border-base-300 bg-base-100 p-4"
          aria-labelledby="issues-title"
        >
          <div class="mb-3">
            <h2 id="issues-title" class="font-semibold">Recent issues</h2>
            <p class="text-xs text-base-content/60">
              Bounded safe metadata only. Open an attempt for canonical investigation evidence.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Tenant</th>
                  <th>Diagnosis</th>
                  <th>Recovery</th>
                  <th>Phase</th>
                  <th>Model</th>
                  <th>Occurred</th>
                  <th><span class="sr-only">Investigation</span></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={issue <- @analytics.recent_issues}>
                  <td>{issue.tenant_name}</td>
                  <td>{diagnosis_label(issue)}</td>
                  <td>
                    <.status value={if(issue.recovered, do: :recovered, else: :unrecovered)} compact />
                  </td>
                  <td>{issue.workflow_phase || "Unavailable"}</td>
                  <td>{issue.model}</td>
                  <td>{format_datetime(issue.occurred_at)}</td>
                  <td>
                    <.link
                      navigate={attempt_path(issue, @return_to)}
                      class="btn btn-ghost btn-xs"
                    >
                      Investigate
                    </.link>
                  </td>
                </tr>
                <tr :if={@analytics.recent_issues == []}>
                  <td colspan="7" class="text-base-content/60">No failures match this view.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :rows, :list, required: true
  attr :unit, :string, required: true

  defp dimension_table(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4">
      <h2 class="font-semibold">{@title}</h2>
      <p class="mt-1 text-xs text-base-content/60">
        Attempts, outcomes, tokens, and estimated cost by {@unit |> String.downcase()}.
      </p>
      <div class="mt-3 overflow-x-auto">
        <table class="table table-sm">
          <thead>
            <tr>
              <th>{@unit}</th>
              <th>Attempts</th>
              <th>Succeeded</th>
              <th>Failed</th>
              <th>Tokens</th>
              <th>Cost</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @rows}>
              <td class="max-w-64 break-words">{humanize(row.label)}</td>
              <td>{row.attempts}</td>
              <td>{row.succeeded}</td>
              <td>{row.failed}</td>
              <td>{format_integer(row.tokens)}</td>
              <td>{format_decimal_money(row.estimated_cost_micros)}</td>
            </tr>
            <tr :if={@rows == []}>
              <td colspan="6" class="text-base-content/60">No dimension data.</td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>
    """
  end

  def filter_form(filters) do
    to_form(
      %{
        "from" => Date.to_iso8601(filters.date_from),
        "to" => Date.to_iso8601(filters.date_to),
        "tenant" => if(filters.fixed_tenant?, do: "", else: filters.tenant_id || ""),
        "phase" => filters.phase || "",
        "model" => filters.model || "",
        "route" => filters.route || "",
        "outcome" => filters.outcome || "",
        "diagnosis" => filters.diagnosis || ""
      },
      as: :filters
    )
  end

  def filter_error_message(errors) do
    errors
    |> Enum.sort_by(fn {field, _messages} -> field end)
    |> Enum.map_join("; ", fn {field, messages} ->
      "#{field |> Atom.to_string() |> String.replace("_", " ")} #{Enum.join(messages, ", ")}"
    end)
  end

  defp outcome_options do
    [{"All outcomes", ""}] ++ Enum.map(Filters.outcomes(), &{humanize(&1), &1})
  end

  defp diagnosis_options do
    [{"All diagnoses", ""}] ++ Enum.map(Filters.diagnoses(), &{humanize(&1), &1})
  end

  defp window_label(window) do
    "#{window.date_from} to #{window.date_to} · #{window.days} days · #{window.timezone} · maximum #{window.maximum_days} days"
  end

  defp recovery_denominator(summary),
    do: max(summary.message_cohort_count - summary.first_pass_success_count, 0)

  defp failure_status(0), do: "healthy"
  defp failure_status(_count), do: "critical"

  defp diagnosis_label(%{diagnosis: %{label: label}}), do: label
  defp diagnosis_label(_issue), do: "Unknown failure"

  defp attempt_path(issue, return_to) do
    query = URI.encode_query(%{"return_to" => return_to})
    "/admin/tenants/#{issue.tenant_id}/attempts/#{issue.attempt_id}?#{query}"
  end

  defp format_percent(nil), do: "Unavailable"
  defp format_percent(%Decimal{} = value), do: "#{Decimal.to_string(value, :normal)}%"

  defp format_latency_pair(nil, nil), do: "Unavailable"
  defp format_latency_pair(p50, p95), do: "#{p50 || "-"} / #{p95 || "-"} ms"

  defp format_decimal_money(%Decimal{} = micros) do
    amount =
      micros
      |> Decimal.div(Decimal.new(1_000_000))
      |> Decimal.round(6)
      |> Decimal.to_string(:normal)

    "$#{amount}"
  end

  defp format_integer(%Decimal{} = value),
    do: value |> Decimal.round(0) |> Decimal.to_string(:normal)

  defp format_integer(value) when is_integer(value), do: Integer.to_string(value)
  defp format_integer(nil), do: "0"

  defp humanize(nil), do: "Unavailable"

  defp humanize(value) do
    value
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end
end
