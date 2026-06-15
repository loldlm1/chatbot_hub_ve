defmodule AgenticAssistantPlatformVeWeb.Admin.ConversationsLive.Show do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.ReturnPath
  alias AgenticAssistantPlatformVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id, "session_id" => session_id} = params, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)
    return_to = ReturnPath.session(tenant.id, params["return_to"])

    case AdminOperations.session_workspace(scope, session_id, return_to: return_to) do
      {:ok, workspace} ->
        {:ok,
         socket
         |> assign(:page_title, "Session Workspace")
         |> assign(:tenant, tenant)
         |> assign(:workspace, workspace)
         |> assign(:return_to, return_to)}

      {:error, :not_found} ->
        raise Ecto.NoResultsError, queryable: AgenticAssistantPlatformVe.Chat.Session
    end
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
        title="Session workspace"
        subtitle={"#{@tenant.name} · #{@workspace.session.id}"}
        back={@return_to}
      >
        <:actions>
          <a
            href={~p"/admin/tenants/#{@tenant.id}/exports/sessions/#{@workspace.session.id}"}
            download
            class="btn btn-outline btn-sm"
          >
            <.icon name="hero-arrow-down-tray" class="size-4" /> Export safe JSON
          </a>
        </:actions>
      </.admin_header>

      <section
        class="rounded-lg border border-base-300 bg-base-100 p-4"
        aria-labelledby="session-summary-title"
        data-session-workspace={@workspace.session.id}
      >
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Summary
            </p>
            <h2 id="session-summary-title" class="mt-1 font-semibold">
              What happened in this conversation
            </h2>
            <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
              Start with outcome, bounded context, and turn navigation. Raw prompts, provider
              payloads, credentials, hidden reasoning, and full transcripts are not exposed here.
            </p>
          </div>
          <.status value={@workspace.overview.outcome} />
        </div>

        <div class="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
          <.metric label="Visible turns" value={@workspace.overview.total_turns} />
          <.metric label="Provider requests" value={@workspace.overview.provider_requests} />
          <.metric label="Total tokens" value={@workspace.overview.total_tokens} />
          <.metric
            label="Estimated cost"
            value={format_money_micros(@workspace.overview.estimated_cost_micros)}
          />
          <.metric
            label="Rendered context"
            value={"#{@workspace.redacted_context.rendered_count}/#{@workspace.redacted_context.rendered_limit}"}
            detail="Redacted messages"
          />
        </div>

        <div class="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
          <.metric
            label="Failed turns"
            value={@workspace.overview.user_visible_turn_failures}
            detail="User-visible terminal failures"
          />
          <.metric
            label="Provider attempt failures"
            value={@workspace.overview.provider_attempt_failures}
            detail="Failed or retrying LLM attempts"
          />
          <.metric
            label="Workflow step failures"
            value={@workspace.overview.workflow_step_failures}
            detail="Durable workflow-step failures"
          />
          <.metric
            label="Runtime worker failures"
            value={@workspace.overview.runtime_worker_failures}
            detail="Discarded or retryable Platform workers"
          />
          <.metric
            label="Watchdog timeouts"
            value={@workspace.overview.backend_watchdog_timeouts}
            detail="Backend turn deadline failures"
          />
        </div>

        <p
          :if={@workspace.overview.outcome_reason}
          class="mt-3 text-sm leading-6 text-base-content/70"
        >
          Review reason: <span class="font-semibold">{@workspace.overview.outcome_reason}</span>
        </p>
      </section>

      <.admin_budget_meters
        context={@workspace.context_pressure}
        spend={@workspace.provider_spend}
      />

      <.diagnosis :if={@workspace.primary_diagnosis} diagnosis={@workspace.primary_diagnosis} />

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Investigation path
            </p>
            <h2 class="mt-1 font-semibold">Turns</h2>
            <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
              Open a turn to inspect workflow timeline, retry/fallback evidence, attempts,
              manifests, and raw-safe metadata while preserving this conversation return state.
            </p>
          </div>
          <.evidence_level level="summary" />
        </div>

        <div class="mt-4 grid gap-3">
          <article
            :for={turn <- @workspace.turns}
            class="rounded-md border border-base-300 bg-base-200/25 p-3"
            data-session-turn={turn.id}
          >
            <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
              <div class="min-w-0">
                <div class="flex flex-wrap items-center gap-2">
                  <h3 class="admin-technical-value font-semibold">{turn.id}</h3>
                  <.status value={turn.status} compact />
                  <.status value={turn.public_status || "unknown"} compact />
                </div>
                <p class="mt-2 text-sm text-base-content/70">
                  {turn.user_preview || "No retained user preview."}
                </p>
                <p class="mt-1 text-xs text-base-content/55">
                  Retries: {turn.retry_count || 0} · Completed {format_datetime(turn.completed_at)}
                </p>
              </div>
              <.link
                navigate={turn_path(@tenant.id, @workspace.session.id, turn.id, @return_to)}
                class="btn btn-outline btn-sm"
              >
                Open turn
              </.link>
            </div>
          </article>
          <.state_panel
            :if={@workspace.turns == []}
            kind={:empty}
            title="No turns"
            message="No shopper-visible turns have been retained for this session."
          />
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Bounded redacted context
            </p>
            <h2 class="mt-1 font-semibold">Retained conversation context</h2>
            <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
              {@workspace.redacted_context.copy}
            </p>
          </div>
          <.evidence_level level="raw_safe" />
        </div>

        <dl class="mt-4 grid gap-3 text-sm sm:grid-cols-2 lg:grid-cols-4">
          <div class="rounded-md border border-base-300 bg-base-200/25 p-3">
            <dt class="text-base-content/60">Redaction policy</dt>
            <dd class="mt-1 font-semibold">{@workspace.redacted_context.redaction_policy}</dd>
          </div>
          <div class="rounded-md border border-base-300 bg-base-200/25 p-3">
            <dt class="text-base-content/60">Retention policy</dt>
            <dd class="mt-1 font-semibold">{@workspace.redacted_context.retention_policy}</dd>
          </div>
          <div class="rounded-md border border-base-300 bg-base-200/25 p-3">
            <dt class="text-base-content/60">Read window</dt>
            <dd class="mt-1 font-semibold">
              {@workspace.redacted_context.read_window_limit} messages max
            </dd>
          </div>
          <div class="rounded-md border border-base-300 bg-base-200/25 p-3">
            <dt class="text-base-content/60">Full transcript export</dt>
            <dd class="mt-1 font-semibold">Unavailable</dd>
          </div>
        </dl>

        <div class="mt-4 space-y-2">
          <article
            :for={message <- @workspace.redacted_context.messages}
            class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
          >
            <div class="mb-1 flex items-center justify-between gap-2 text-xs text-base-content/60">
              <span>{message.sequence} · {message.role}</span>
              <span>{format_datetime(message.inserted_at)}</span>
            </div>
            <p class="whitespace-pre-wrap">{message.content_redacted}</p>
          </article>
          <p :if={@workspace.redacted_context.messages == []} class="text-sm text-base-content/60">
            No retained redacted messages for this conversation.
          </p>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-4">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Diagnostics
          </p>
          <h2 class="mt-1 font-semibold">Memory and runtime summary</h2>
          <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
            Bounded memory state, context-budget counters, and Platform runtime diagnostics. These are
            diagnostic signals only, not transcript or provider payload exports.
          </p>
        </div>

        <div class="grid gap-3 md:grid-cols-2 xl:grid-cols-4">
          <.metric label="Memory summaries" value={@workspace.memory_runtime.memory_counts.summaries} />
          <.metric label="Peer cards" value={@workspace.memory_runtime.memory_counts.peer_cards} />
          <.metric label="Observations" value={@workspace.memory_runtime.memory_counts.observations} />
          <.metric
            label="Runtime diagnostics"
            value={length(@workspace.memory_runtime.runtime_diagnostics)}
          />
        </div>

        <div class="mt-4 grid gap-4 lg:grid-cols-2">
          <div class="rounded-md border border-base-300 bg-base-200/25 p-3">
            <h3 class="font-semibold">Context budget</h3>
            <dl class="mt-3 grid grid-cols-2 gap-2 text-sm">
              <dt class="text-base-content/60">Mode</dt>
              <dd>{@workspace.memory_runtime.budget_mode || "-"}</dd>
              <dt class="text-base-content/60">Retained messages</dt>
              <dd>{@workspace.memory_runtime.retained_message_count}</dd>
              <dt class="text-base-content/60">Retained tokens</dt>
              <dd>{@workspace.memory_runtime.retained_transcript_tokens}</dd>
            </dl>
          </div>
          <div class="rounded-md border border-base-300 bg-base-200/25 p-3">
            <h3 class="font-semibold">Current summary</h3>
            <p
              :if={@workspace.memory_runtime.current_summary}
              class="mt-3 whitespace-pre-wrap text-sm"
            >
              {@workspace.memory_runtime.current_summary.content_redacted}
            </p>
            <p
              :if={!@workspace.memory_runtime.current_summary}
              class="mt-3 text-sm text-base-content/60"
            >
              No current AgentMemory summary is active for this conversation.
            </p>
          </div>
        </div>

        <div :if={@workspace.memory_runtime.runtime_diagnostics != []} class="mt-4 space-y-2">
          <article
            :for={diagnostic <- @workspace.memory_runtime.runtime_diagnostics}
            class="rounded-md border border-base-300 bg-base-200/25 p-3 text-sm"
          >
            <div class="flex flex-wrap items-center gap-2">
              <span class="font-semibold">{runtime_origin_label(diagnostic.origin)}</span>
              <.status value={diagnostic.state} compact />
            </div>
            <p class="mt-2 whitespace-pre-wrap text-base-content/70">
              {diagnostic.latest_error || "No safe error text recorded."}
            </p>
          </article>
        </div>
      </section>

      <.safe_code_viewer
        id="session-workspace-raw-safe"
        label="Raw safe session metadata"
        content={@workspace.safe_metadata}
        format={:json}
      />
    </Layouts.app>
    """
  end

  defp turn_path(tenant_id, session_id, turn_id, return_to) do
    current =
      ~p"/admin/tenants/#{tenant_id}/conversations/#{session_id}?#{%{return_to: return_to}}"

    ~p"/admin/tenants/#{tenant_id}/turns/#{turn_id}?#{%{return_to: current}}"
  end

  defp runtime_origin_label("platform_runtime_job"), do: "Platform runtime job"
  defp runtime_origin_label("platform_runtime_warning"), do: "Platform runtime warning"
  defp runtime_origin_label(origin), do: origin || "Unknown runtime signal"
end
