defmodule AgenticAssistantPlatformVeWeb.AdminEvidenceComponents do
  use AgenticAssistantPlatformVeWeb, :html

  import AgenticAssistantPlatformVeWeb.AdminComponents

  attr :comparison, :map, required: true

  def attempt_comparison(assigns) do
    ~H"""
    <section
      class="rounded-lg border border-base-300 bg-base-100 p-4"
      aria-labelledby="attempt-comparison-title"
      data-attempt-comparison
    >
      <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Safe comparison
          </p>
          <h2 id="attempt-comparison-title" class="mt-1 font-semibold">
            Compare attempts
          </h2>
          <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
            Select up to {@comparison.maximum_selection}. Only route, model, outcome, time, token,
            cost, and diagnosis fields are compared.
          </p>
        </div>
        <span class="text-xs text-base-content/60">
          {length(@comparison.selected_ids)}/{@comparison.maximum_selection} selected
        </span>
      </div>

      <div class="mt-4 flex flex-wrap gap-2" role="group" aria-label="Attempts to compare">
        <button
          :for={row <- @comparison.available}
          type="button"
          class={[
            "btn btn-sm",
            row.id in @comparison.selected_ids && "btn-primary",
            row.id not in @comparison.selected_ids && "btn-outline"
          ]}
          aria-pressed={to_string(row.id in @comparison.selected_ids)}
          phx-click="toggle_compare"
          phx-value-attempt_id={row.id}
        >
          Attempt {row.id}
        </button>
      </div>

      <.state_panel
        :if={length(@comparison.selected) < 2}
        kind={:empty}
        title="Select another attempt"
        message="Choose at least two attempts to compare their approved operational fields."
      />

      <div :if={length(@comparison.selected) >= 2} class="mt-4">
        <div class="grid gap-3 md:hidden">
          <article
            :for={row <- @comparison.selected}
            class="rounded-md border border-base-300 bg-base-200/25 p-3"
            data-compared-attempt={row.id}
          >
            <div class="flex items-start justify-between gap-3">
              <h3 class="font-semibold">Attempt {row.id}</h3>
              <.status value={row.outcome || "unknown"} compact />
            </div>
            <dl class="mt-3 grid grid-cols-2 gap-3 text-sm">
              <.comparison_value label="Route" value={row.route} />
              <.comparison_value label="Model" value={row.model} />
              <.comparison_value label="Wall time" value={duration(row.wall_time_ms)} />
              <.comparison_value label="Provider time" value={duration(row.provider_time_ms)} />
              <.comparison_value label="Tokens" value={row.total_tokens} />
              <.comparison_value label="Estimated cost" value={money(row.estimated_cost_micros)} />
              <.comparison_value label="Diagnosis" value={row.diagnosis} />
            </dl>
          </article>
        </div>

        <div class="hidden overflow-x-auto rounded-md border border-base-300 md:block">
          <table class="table table-sm min-w-[72rem]">
            <thead>
              <tr>
                <th>Attempt</th>
                <th>Route</th>
                <th>Provider / model</th>
                <th>Outcome</th>
                <th>Wall time</th>
                <th>Provider time</th>
                <th>Tokens</th>
                <th>Estimated cost</th>
                <th>Provider cost</th>
                <th>Diagnosis</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @comparison.selected} data-compared-attempt={row.id}>
                <td class="font-semibold">{row.id}</td>
                <td>{display(row.route)}</td>
                <td>{display(row.provider)} / {display(row.model)}</td>
                <td><.status value={row.outcome || "unknown"} compact /></td>
                <td>{duration(row.wall_time_ms)}</td>
                <td>{duration(row.provider_time_ms)}</td>
                <td>{row.total_tokens || 0}</td>
                <td>{money(row.estimated_cost_micros)}</td>
                <td>{money(row.provider_actual_cost_micros)}</td>
                <td>{display(row.diagnosis)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </section>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp comparison_value(assigns) do
    ~H"""
    <div>
      <dt class="text-xs text-base-content/55">{@label}</dt>
      <dd class="mt-0.5 break-words font-medium">{display(@value)}</dd>
    </div>
    """
  end

  defp duration(nil), do: "Unavailable"
  defp duration("unavailable"), do: "Unavailable"
  defp duration(value), do: "#{value} ms"

  defp money(nil), do: "Unavailable"
  defp money("unavailable"), do: "Unavailable"
  defp money(value), do: format_money_micros(value)

  defp display(value) when value in [nil, ""], do: "Unavailable"
  defp display(value), do: to_string(value)
end
