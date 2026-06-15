defmodule AgenticAssistantPlatformVeWeb.Admin.ActivityLive.Show do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.LLM.ProviderPathEvents
  alias AgenticAssistantPlatformVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    {:ok,
     socket
     |> assign(:page_title, activity_title(Map.get(socket.assigns, :live_action)))
     |> assign(:tenant, tenant)
     |> assign(:activity, AdminOperations.activity_summary(scope))
     |> assign(:provider_path_statistics, ProviderPathEvents.recent_statistics(scope, limit: 12))}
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
      <.admin_header
        title={activity_title(@live_action)}
        subtitle={@tenant.name}
        back={~p"/admin/tenants/#{@tenant.id}"}
      />

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <.stat label="Messages" value={@activity.messages} />
        <.stat label="Summaries" value={@activity.summaries} />
        <.stat label="Memory sessions" value={count_total(@activity.agent_memory.sessions)} />
        <.stat label="Memory expired records" value={@activity.agent_memory.expired_total} />
        <.stat label="Retrieval traces" value={@activity.retrieval_traces} />
        <.stat
          label="Historical estimated LLM cost"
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
        <section class="rounded-lg border border-base-300 bg-base-100 p-4 lg:col-span-2">
          <div class="mb-3">
            <h2 class="font-semibold">AgentMemory</h2>
            <p class="text-xs text-base-content/60">
              Aggregate memory products, pruning backlog, and queue health only.
            </p>
          </div>

          <div class="grid gap-4 lg:grid-cols-3">
            <div>
              <h3 class="text-xs font-semibold uppercase text-base-content/60">Products</h3>
              <dl class="mt-2 grid grid-cols-2 gap-x-4 gap-y-2 text-sm">
                <dt class="text-base-content/60">Events</dt>
                <dd class="text-right font-medium">{@activity.agent_memory.events}</dd>
                <dt class="text-base-content/60">Observations</dt>
                <dd class="text-right font-medium">
                  {count_value(@activity.agent_memory.observations, "accepted")}
                </dd>
                <dt class="text-base-content/60">Conclusions</dt>
                <dd class="text-right font-medium">
                  {count_value(@activity.agent_memory.conclusions, "accepted")}
                </dd>
                <dt class="text-base-content/60">Peer cards</dt>
                <dd class="text-right font-medium">
                  {count_value(@activity.agent_memory.peer_cards, "active")}
                </dd>
                <dt class="text-base-content/60">Summaries</dt>
                <dd class="text-right font-medium">
                  {count_total(@activity.agent_memory.summaries)}
                </dd>
                <dt class="text-base-content/60">Rejected candidates</dt>
                <dd class="text-right font-medium">
                  {@activity.agent_memory.rejected_candidate_count}
                </dd>
              </dl>
            </div>

            <div>
              <h3 class="text-xs font-semibold uppercase text-base-content/60">Attempts</h3>
              <div class="mt-2">
                <.count_table rows={@activity.agent_memory.reasoning_attempts_by_type} />
              </div>
            </div>

            <div>
              <h3 class="text-xs font-semibold uppercase text-base-content/60">Expired Records</h3>
              <dl class="mt-2 grid grid-cols-2 gap-x-4 gap-y-2 text-sm">
                <dt class="text-base-content/60">Events</dt>
                <dd class="text-right font-medium">
                  {@activity.agent_memory.expired_records.events}
                </dd>
                <dt class="text-base-content/60">Products</dt>
                <dd class="text-right font-medium">
                  {expired_product_count(@activity.agent_memory.expired_records)}
                </dd>
                <dt class="text-base-content/60">Manifests</dt>
                <dd class="text-right font-medium">
                  {@activity.agent_memory.expired_records.context_manifests}
                </dd>
                <dt class="text-base-content/60">Attempts</dt>
                <dd class="text-right font-medium">
                  {@activity.agent_memory.expired_records.reasoning_attempts}
                </dd>
              </dl>
            </div>
          </div>

          <div class="mt-4 overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Queue</th>
                  <th>Worker</th>
                  <th>State</th>
                  <th>Count</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={job <- @activity.agent_memory.queue}>
                  <td>{job.queue}</td>
                  <td>{job.worker_name}</td>
                  <td><.badge value={job.state} /></td>
                  <td>{job.count}</td>
                </tr>
                <tr :if={@activity.agent_memory.queue == []}>
                  <td colspan="4" class="text-base-content/60">No AgentMemory jobs queued.</td>
                </tr>
              </tbody>
            </table>
          </div>

          <div class="mt-4 overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Attempt</th>
                  <th>Type</th>
                  <th>Status</th>
                  <th>Provider</th>
                  <th>Schema</th>
                  <th>Range</th>
                  <th>Events</th>
                  <th>Accepted</th>
                  <th>Rejected</th>
                  <th>Error</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={attempt <- @activity.agent_memory.recent_reasoning_attempts}>
                  <td>{attempt.id}</td>
                  <td>{attempt.attempt_type}</td>
                  <td><.badge value={attempt.status} /></td>
                  <td>{provider_model(attempt)}</td>
                  <td>{schema_label(attempt)}</td>
                  <td>{sequence_range(attempt)}</td>
                  <td>{attempt.source_event_count}</td>
                  <td>{attempt.accepted_count}</td>
                  <td>{attempt.rejected_count}</td>
                  <td>{attempt.error_type || "-"}</td>
                </tr>
                <tr :if={@activity.agent_memory.recent_reasoning_attempts == []}>
                  <td colspan="10" class="text-base-content/60">No memory attempts yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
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
                  <th>Stored cost</th>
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
            <h2 class="font-semibold">Recent chats</h2>
            <p class="text-xs text-base-content/60">
              Session-first audit with redacted transcript, child turns, token totals, and failures.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Chat</th>
                  <th>Status</th>
                  <th>Messages</th>
                  <th>Turns</th>
                  <th>Requests</th>
                  <th>Failures</th>
                  <th>Tokens</th>
                  <th>Stored cost</th>
                  <th>Last seen</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={row <- @activity.recent_chat_sessions}>
                  <td>
                    <.link
                      navigate={~p"/admin/tenants/#{@tenant.id}/conversations/#{row.session.id}"}
                      class="link link-primary"
                    >
                      {row.session.id}
                    </.link>
                  </td>
                  <td><.badge value={row.session.status} /></td>
                  <td>{row.analytics.total_messages}</td>
                  <td>{row.analytics.total_turns}</td>
                  <td>{row.analytics.provider_requests}</td>
                  <td>{row.analytics.failed_attempts}</td>
                  <td>{row.analytics.input_tokens + row.analytics.output_tokens}</td>
                  <td>{format_money_micros(row.analytics.estimated_cost_micros)}</td>
                  <td>{format_datetime(row.session.last_seen_at)}</td>
                </tr>
                <tr :if={@activity.recent_chat_sessions == []}>
                  <td colspan="9" class="text-base-content/60">No chats yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="mb-3">
            <h2 class="font-semibold">Recent chat turns</h2>
            <p class="text-xs text-base-content/60">
              Turn-level diagnostics remain available as drill-down children.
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
                  <td>
                    <.link
                      navigate={~p"/admin/tenants/#{@tenant.id}/turns/#{turn.id}"}
                      class="link link-primary"
                    >
                      {turn.id}
                    </.link>
                  </td>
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
                  <th>Phase</th>
                  <th>Route</th>
                  <th>Status</th>
                  <th>Error</th>
                  <th>Latency</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={attempt <- @activity.recent_llm_attempts}>
                  <td>
                    <.link
                      navigate={~p"/admin/tenants/#{@tenant.id}/attempts/#{attempt.id}"}
                      class="link link-primary"
                    >
                      {attempt.id}
                    </.link>
                  </td>
                  <td>
                    <.link
                      :if={attempt.turn_id}
                      navigate={~p"/admin/tenants/#{@tenant.id}/turns/#{attempt.turn_id}"}
                      class="link link-primary"
                    >
                      {attempt.turn_id}
                    </.link>
                    <span :if={!attempt.turn_id}>-</span>
                  </td>
                  <td>{attempt.provider}</td>
                  <td>{attempt.model}</td>
                  <td>{attempt.workflow_phase || "-"}</td>
                  <td>{attempt.route_id || "-"}</td>
                  <td><.badge value={attempt.status} /></td>
                  <td>{attempt.error_type || "-"}</td>
                  <td>{attempt.latency_ms || "-"} ms</td>
                </tr>
                <tr :if={@activity.recent_llm_attempts == []}>
                  <td colspan="9" class="text-base-content/60">No LLM attempts yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="mb-3">
            <h2 class="font-semibold">Provider reliability</h2>
            <p class="text-xs text-base-content/60">
              Seven-day provider-path outcomes for routing and retry-cost debugging.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Provider</th>
                  <th>Model</th>
                  <th>OpenRouter path</th>
                  <th>Status</th>
                  <th>Failure</th>
                  <th>Count</th>
                  <th>Retries</th>
                  <th>Failed cost</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={row <- @provider_path_statistics}>
                  <td>{row.provider}</td>
                  <td>{row.requested_model}</td>
                  <td>{row.openrouter_provider_name || "-"}</td>
                  <td><.badge value={row.path_status} /></td>
                  <td>{row.failure_category || "-"}</td>
                  <td>{row.count}</td>
                  <td>{row.retry_count || 0}</td>
                  <td>{format_money_micros(row.failed_estimated_cost_micros || 0)}</td>
                </tr>
                <tr :if={@provider_path_statistics == []}>
                  <td colspan="8" class="text-base-content/60">No provider path statistics yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="mb-3">
            <h2 class="font-semibold">Recent workflow steps</h2>
            <p class="text-xs text-base-content/60">
              Safe planner, tool, and answer diagnostics only.
            </p>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Turn</th>
                  <th>Step</th>
                  <th>Stage</th>
                  <th>Workflow</th>
                  <th>Outcome</th>
                  <th>Route</th>
                  <th>Status</th>
                  <th>Error</th>
                  <th>Latency</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={step <- @activity.recent_workflow_steps}>
                  <td>
                    <.link
                      navigate={~p"/admin/tenants/#{@tenant.id}/turns/#{step.turn_id}"}
                      class="link link-primary"
                    >
                      {step.turn_id}
                    </.link>
                  </td>
                  <td>{step.step_index}</td>
                  <td>{step.stage}</td>
                  <td>{step.workflow_contract || "-"}</td>
                  <td>{step.answer_kind || step.final_effort || "-"}</td>
                  <td>{step.route_id || "-"}</td>
                  <td><.badge value={step.status} /></td>
                  <td>{step.error_type || "-"}</td>
                  <td>{step.latency_ms || "-"} ms</td>
                </tr>
                <tr :if={@activity.recent_workflow_steps == []}>
                  <td colspan="9" class="text-base-content/60">No workflow steps yet.</td>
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
        Chat audit renders stored redacted transcript content only. Raw prompts, provider reasoning,
        secrets, and raw customer text remain unavailable.
      </p>
    </Layouts.app>
    """
  end

  defp activity_title(:conversations), do: "Conversations"
  defp activity_title(:llm_operations), do: "LLM operations"
  defp activity_title(_action), do: "Tenant activity"

  defp count_total(counts) when is_map(counts), do: counts |> Map.values() |> Enum.sum()
  defp count_total(_counts), do: 0

  defp count_value(counts, key) when is_map(counts), do: Map.get(counts, key, 0)
  defp count_value(_counts, _key), do: 0

  defp expired_product_count(expired_records) do
    [:observations, :conclusions, :peer_cards, :summaries]
    |> Enum.map(&Map.get(expired_records, &1, 0))
    |> Enum.sum()
  end

  defp provider_model(%{provider: provider, model: model})
       when is_binary(provider) and is_binary(model),
       do: "#{provider}/#{model}"

  defp provider_model(%{provider: provider}) when is_binary(provider), do: provider
  defp provider_model(_attempt), do: "-"

  defp schema_label(%{schema_name: name, schema_version: version})
       when is_binary(name) and is_integer(version),
       do: "#{name} v#{version}"

  defp schema_label(%{schema_name: name}) when is_binary(name), do: name
  defp schema_label(_attempt), do: "-"

  defp sequence_range(%{source_start_sequence: start_sequence, source_end_sequence: end_sequence})
       when is_integer(start_sequence) and is_integer(end_sequence),
       do: "#{start_sequence}-#{end_sequence}"

  defp sequence_range(_attempt), do: "-"
end
