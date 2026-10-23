defmodule AgenticAssistantPlatformVeWeb.NativeDiagnosticsComponents do
  use AgenticAssistantPlatformVeWeb, :html
  import AgenticAssistantPlatformVeWeb.AdminComponents
  attr :audit, :map, required: true
  attr :tenant_id, :integer, required: true

  def diagnostics(assigns) do
    ~H"""
    <div class="space-y-6" data-native-diagnostics>
      <div class="grid gap-3 sm:grid-cols-3">
        <.metric label="Actual sends" value={@audit.analytics.provider_request_count} />
        <.metric
          label="Known provider cost subtotal"
          value={format_money_micros(@audit.analytics.provider_actual_cost_micros)}
        />
        <.metric
          label="Cost coverage"
          value={"#{@audit.analytics.cost_count}/#{@audit.analytics.provider_request_count}"}
        />
      </div>
      <section class="overflow-x-auto">
        <h2 class="font-semibold">Native runs</h2>
        <table class="table">
          <thead>
            <tr>
              <th>Run</th>
              <th>Profile / purpose</th>
              <th>Status</th>
              <th>Provider / tool / child calls</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={run <- @audit.runs}>
              <td>
                <.link navigate={~p"/admin/agent-runs/#{run.id}?#{%{scope: "tenant:#{@tenant_id}"}}"}>
                  {run.id}
                </.link>
              </td>
              <td>{run.profile} / {run.purpose}</td>
              <td>{run.status} {run.terminal_reason}</td>
              <td>{run.provider_calls} / {run.tool_calls} / {run.child_count}</td>
            </tr>
          </tbody>
        </table>
      </section>
      <section class="overflow-x-auto">
        <h2 class="font-semibold">Actual provider sends</h2>
        <table class="table">
          <thead>
            <tr>
              <th>Provider / model</th>
              <th>Outcome</th>
              <th>Accounting</th>
              <th>Input / output tokens</th>
              <th>Known cost</th>
              <th>Latency (ms)</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={send <- @audit.dispatches}>
              <td>{send.provider} / {send.model}</td>
              <td>{send.outcome || "Pending"}</td>
              <td>{send.accounting_status}</td>
              <td>{send.input_tokens || "—"} / {send.output_tokens || "—"}</td>
              <td>{format_money_micros(send.provider_actual_cost_micros)}</td>
              <td>{send.latency_ms || "—"}</td>
            </tr>
          </tbody>
        </table>
      </section>
      <p>Open an execution to explicitly expand authorized, filtered content.</p>
    </div>
    """
  end
end
