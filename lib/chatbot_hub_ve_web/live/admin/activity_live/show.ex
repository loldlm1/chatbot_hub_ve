defmodule ChatbotHubVeWeb.Admin.ActivityLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    {:ok,
     socket
     |> assign(:page_title, "Tenant Activity")
     |> assign(:tenant, tenant)
     |> assign(:activity, AdminOperations.activity_summary(scope))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header
        title="Activity summary"
        subtitle={@tenant.name}
        back={~p"/admin/tenants/#{@tenant.id}"}
      />

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <.stat label="Messages" value={@activity.messages} />
        <.stat label="Summaries" value={@activity.summaries} />
        <.stat label="Retrieval traces" value={@activity.retrieval_traces} />
        <.stat
          label="Estimated LLM cost"
          value={format_money_micros(@activity.estimated_cost_micros)}
        />
        <.stat label="Expired messages" value={@activity.retention_backlog.expired_messages} />
        <.stat label="Stale sessions" value={@activity.retention_backlog.stale_sessions} />
      </div>

      <div class="grid gap-4 lg:grid-cols-2">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Chat sessions</h2>
          <.count_table rows={@activity.sessions} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">LLM attempts</h2>
          <.count_table rows={@activity.llm_attempts} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Chat turns</h2>
          <.count_table rows={@activity.turns} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Integration events</h2>
          <.count_table rows={@activity.integration_events} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="mb-3">
            <h2 class="font-semibold">Daily usage</h2>
            <p class="text-xs text-base-content/60">
              Aggregated counts only; no transcript or prompt content.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Date</th>
                  <th>Source</th>
                  <th>Status</th>
                  <th>Events</th>
                  <th>Tokens</th>
                  <th>Cost</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={rollup <- @activity.usage_rollups}>
                  <td>{rollup.date}</td>
                  <td>{rollup.source}</td>
                  <td><.badge value={rollup.status} /></td>
                  <td>{rollup.event_count}</td>
                  <td>{rollup.input_tokens + rollup.output_tokens}</td>
                  <td>{format_money_micros(rollup.estimated_cost_micros)}</td>
                </tr>
                <tr :if={@activity.usage_rollups == []}>
                  <td colspan="6" class="text-base-content/60">No usage rollups yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="mb-3">
            <h2 class="font-semibold">Recent chat turns</h2>
            <p class="text-xs text-base-content/60">
              Safe lifecycle metadata only; no transcript content.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Turn</th>
                  <th>Status</th>
                  <th>Public state</th>
                  <th>Retries</th>
                  <th>Error</th>
                  <th>Started</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={turn <- @activity.recent_chat_turns}>
                  <td>{turn.id}</td>
                  <td><.badge value={turn.status} /></td>
                  <td>{turn.public_status}</td>
                  <td>{turn.retry_count}</td>
                  <td>{turn.error_type || "-"}</td>
                  <td>{format_datetime(turn.inserted_at)}</td>
                </tr>
                <tr :if={@activity.recent_chat_turns == []}>
                  <td colspan="6" class="text-base-content/60">No chat turns yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="mb-3">
            <h2 class="font-semibold">Recent LLM attempts</h2>
            <p class="text-xs text-base-content/60">
              Safe provider diagnostics linked to durable turns.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Attempt</th>
                  <th>Turn</th>
                  <th>Provider</th>
                  <th>Model</th>
                  <th>Status</th>
                  <th>Error</th>
                  <th>Latency</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={attempt <- @activity.recent_llm_attempts}>
                  <td>{attempt.id}</td>
                  <td>{attempt.turn_id || "-"}</td>
                  <td>{attempt.provider}</td>
                  <td>{attempt.model}</td>
                  <td><.badge value={attempt.status} /></td>
                  <td>{attempt.error_type || "-"}</td>
                  <td>{attempt.latency_ms || "-"} ms</td>
                </tr>
                <tr :if={@activity.recent_llm_attempts == []}>
                  <td colspan="7" class="text-base-content/60">No LLM attempts yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="mb-3">
            <h2 class="font-semibold">Recent integration events</h2>
            <p class="text-xs text-base-content/60">
              Safe catalog webhook status only.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Event</th>
                  <th>Status</th>
                  <th>Source</th>
                  <th>Product</th>
                  <th>Received</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={event <- @activity.recent_integration_events}>
                  <td>{event.event_type}</td>
                  <td><span class="badge badge-ghost">{event.status}</span></td>
                  <td>{event.source}/{event.source_store_id}</td>
                  <td>{event.external_id || "Catalog"}</td>
                  <td>{format_datetime(event.received_at)}</td>
                </tr>
                <tr :if={@activity.recent_integration_events == []}>
                  <td colspan="5" class="text-base-content/60">No integration events yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      </div>

      <p class="rounded-lg border border-base-300 bg-base-100 p-4 text-sm text-base-content/70">
        Full chat transcripts and raw prompts are intentionally not rendered in this admin phase.
      </p>
    </Layouts.app>
    """
  end
end
