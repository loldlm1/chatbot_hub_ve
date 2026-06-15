defmodule AgenticAssistantPlatformVeWeb.Admin.TurnsLive.Show do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents
  import AgenticAssistantPlatformVeWeb.AdminEvidenceComponents

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.AttemptComparison
  alias AgenticAssistantPlatformVe.AdminOperations.PromptPreview
  alias AgenticAssistantPlatformVe.AdminOperations.ReturnPath
  alias AgenticAssistantPlatformVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id, "turn_id" => turn_id} = params, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case AdminOperations.turn_workspace(scope, turn_id) do
      {:ok, workspace} ->
        return_to = ReturnPath.turn(tenant.id, workspace.session.id, params["return_to"])
        assistant_profile = Tenants.get_assistant_profile(scope)

        {:ok,
         socket
         |> assign(:page_title, "Turn Workspace")
         |> assign(:tenant, tenant)
         |> assign(:assistant_profile, assistant_profile)
         |> assign(:workspace, workspace)
         |> assign(:return_to, return_to)
         |> assign(:prompt_previews, %{})
         |> assign(:comparison, AttemptComparison.from_turn(workspace, params["compare"]))}

      {:error, :not_found} ->
        raise Ecto.NoResultsError, queryable: AgenticAssistantPlatformVe.Chat.Turn
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    return_to =
      ReturnPath.turn(
        socket.assigns.tenant.id,
        socket.assigns.workspace.session.id,
        params["return_to"]
      )

    {:noreply,
     socket
     |> assign(:return_to, return_to)
     |> assign(
       :comparison,
       AttemptComparison.from_turn(socket.assigns.workspace, params["compare"])
     )}
  end

  @impl true
  def handle_event("toggle_compare", %{"attempt_id" => attempt_id}, socket) do
    case AttemptComparison.toggle(socket.assigns.comparison, attempt_id) do
      {:ok, ids} ->
        {:noreply,
         push_patch(socket,
           to:
             turn_path(
               socket.assigns.tenant.id,
               socket.assigns.workspace.turn.id,
               socket.assigns.return_to,
               ids
             )
         )}

      {:error, :selection_limit} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Compare up to #{AttemptComparison.maximum_selection()} attempts."
         )}
    end
  end

  @impl true
  def handle_event("reveal_prompt_preview", params, socket) do
    case PromptPreview.reveal_from_workspace(socket.assigns.workspace, params,
           assistant_profile: socket.assigns.assistant_profile
         ) do
      {:ok, preview} ->
        record_prompt_preview_reveal(socket, preview)

        {:noreply,
         assign(
           socket,
           :prompt_previews,
           Map.put(socket.assigns.prompt_previews, preview.key, preview)
         )}

      {:error, _reason} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Prompt preview is unavailable from retained safe evidence."
         )}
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
        title="Turn workspace"
        subtitle={"#{@tenant.name} · #{@workspace.turn.id}"}
        back={@return_to}
      >
        <:actions>
          <a
            href={~p"/admin/tenants/#{@tenant.id}/exports/turns/#{@workspace.turn.id}"}
            download
            class="btn btn-outline btn-sm"
          >
            <.icon name="hero-arrow-down-tray" class="size-4" /> Export safe JSON
          </a>
        </:actions>
      </.admin_header>

      <section
        class="rounded-lg border border-base-300 bg-base-100 p-4"
        aria-labelledby="turn-summary-title"
        data-turn-workspace={@workspace.turn.id}
      >
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Summary
            </p>
            <h2 id="turn-summary-title" class="mt-1 font-semibold">
              What happened in this turn
            </h2>
            <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
              This view starts with outcome and workflow timeline before lower-level metadata.
              Retry and fallback events are shown as evidence, not as a hard-coded final answer.
            </p>
          </div>
          <.status value={@workspace.summary.outcome} />
        </div>

        <div class="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
          <.metric label="Provider requests" value={@workspace.summary.provider_requests} />
          <.metric label="Workflow events" value={@workspace.summary.workflow_events} />
          <.metric label="Total tokens" value={@workspace.summary.total_tokens} />
          <.metric
            label="Estimated cost"
            value={format_money_micros(@workspace.summary.estimated_cost_micros)}
          />
          <.metric
            label="Modes"
            value={"#{@workspace.summary.strict_schema_events} strict / #{@workspace.summary.tool_call_events} tool"}
          />
        </div>

        <div class="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
          <.metric
            label="Failed turn"
            value={@workspace.summary.user_visible_turn_failures}
            detail="User-visible terminal failure"
          />
          <.metric
            label="Provider attempt failures"
            value={@workspace.summary.provider_attempt_failures}
            detail="Failed or retrying LLM attempts"
          />
          <.metric
            label="Workflow step failures"
            value={@workspace.summary.workflow_step_failures}
            detail="Durable workflow-step failures"
          />
          <.metric
            label="Runtime worker failures"
            value={@workspace.summary.runtime_worker_failures}
            detail="Discarded or retryable Platform workers"
          />
          <.metric
            label="Watchdog timeouts"
            value={@workspace.summary.backend_watchdog_timeouts}
            detail="Backend turn deadline failures"
          />
        </div>

        <p
          :if={@workspace.summary.outcome_reason}
          class="mt-3 text-sm leading-6 text-base-content/70"
        >
          Review reason: <span class="font-semibold">{@workspace.summary.outcome_reason}</span>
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
              Timeline
            </p>
            <h2 class="mt-1 font-semibold">Workflow timeline</h2>
            <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
              Deterministic order by workflow step, then unstepped attempts. Wall time and
              provider time remain separate when both are available.
            </p>
          </div>
          <.evidence_level level="diagnostics" />
        </div>

        <ol class="mt-4 space-y-3">
          <li
            :for={event <- @workspace.timeline}
            class="rounded-md border border-base-300 bg-base-200/25 p-3"
            data-workflow-event={event.index}
            data-workflow-mode={event.mode}
          >
            <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
              <div class="min-w-0">
                <div class="flex flex-wrap items-center gap-2">
                  <span class="rounded-full bg-base-300 px-2 py-0.5 text-xs font-semibold">
                    #{event.index}
                  </span>
                  <h3 class="font-semibold">{event.title}</h3>
                  <.status value={event.status || "unknown"} compact />
                  <.status value={event.mode} compact />
                </div>
                <p class="mt-2 text-sm leading-6 text-base-content/70">
                  {event.detail || "No additional safe detail recorded."}
                </p>
                <p class="mt-1 text-xs text-base-content/55">
                  Phase {event.phase || "-"} · Route {event.route_id || "-"} · Model {event.model ||
                    "-"}
                </p>
                <div
                  :if={timeline_evidence_badges(event) != []}
                  class="mt-2 flex min-w-0 flex-wrap gap-1.5"
                  aria-label="Safe timeline evidence"
                >
                  <span
                    :for={{label, value} <- timeline_evidence_badges(event)}
                    class="rounded-md bg-base-300/70 px-2 py-1 text-xs text-base-content/75"
                  >
                    <span class="font-semibold">{label}:</span> {value}
                  </span>
                </div>
              </div>
              <.link
                :if={event.attempt_id}
                navigate={
                  attempt_path(
                    @tenant.id,
                    event.attempt_id,
                    @workspace.turn.id,
                    @return_to,
                    @comparison.selected_ids
                  )
                }
                class="btn btn-ghost btn-sm"
              >
                Attempt {event.attempt_id}
              </.link>
            </div>
            <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-4">
              <div>
                <dt class="text-base-content/60">Wall time</dt>
                <dd>{duration_ms(event.wall_elapsed_ms)}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Provider time</dt>
                <dd>{duration_ms(event.provider_elapsed_ms)}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Fallback latency</dt>
                <dd>{duration_ms(event.latency_ms)}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Tokens</dt>
                <dd>{event.tokens || 0}</dd>
              </div>
            </dl>
          </li>
        </ol>

        <.state_panel
          :if={@workspace.timeline == []}
          kind={:empty}
          title="No workflow timeline"
          message="No durable workflow steps or provider attempts were retained for this turn."
        />
      </section>

      <.attempt_comparison comparison={@comparison} />

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-4">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Diagnostics
          </p>
          <h2 class="mt-1 font-semibold">Route, schema, tool, and runtime evidence</h2>
          <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
            These panels contain allowlisted diagnostic summaries only. They are linked to raw-safe
            metadata below for deep inspection.
          </p>
        </div>

        <div class="grid gap-4 lg:grid-cols-2">
          <.diagnostic_panel
            title="Retry and fallback"
            empty="No retry or fallback evidence recorded."
            rows={@workspace.diagnostics.retry_fallback}
          />
          <.diagnostic_panel
            title="Strict schema"
            empty="No structured-output evidence recorded."
            rows={@workspace.diagnostics.strict_schema}
          />
          <.diagnostic_panel
            title="Native tool loop"
            empty="No native tool-loop audit recorded."
            rows={@workspace.diagnostics.tool_calls}
          />
          <.diagnostic_panel
            title="Platform runtime"
            empty="No Platform runtime diagnostics for this turn."
            rows={@workspace.diagnostics.runtime_diagnostics}
          />
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Bounded context
            </p>
            <h2 class="mt-1 font-semibold">Linked sanitized context</h2>
            <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
              {@workspace.redacted_context.copy}
            </p>
          </div>
          <.evidence_level level="raw_safe" />
        </div>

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
            No retained redacted messages are linked to this turn.
          </p>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Response
          </p>
          <h2 class="mt-1 font-semibold">Assistant response</h2>
        </div>
        <div
          :if={@workspace.assistant_response}
          class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
        >
          <div class="mb-1 flex items-center justify-between gap-2 text-xs text-base-content/60">
            <span>
              {@workspace.assistant_response.sequence} · {@workspace.assistant_response.role}
            </span>
            <span>{format_datetime(@workspace.assistant_response.inserted_at)}</span>
          </div>
          <p class="whitespace-pre-wrap">{@workspace.assistant_response.content_redacted}</p>
        </div>
        <p :if={!@workspace.assistant_response} class="text-sm text-base-content/60">
          No assistant response was stored for this turn.
        </p>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-4">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Safe evidence
          </p>
          <h2 class="mt-1 font-semibold">Prompt, workflow, and structured evidence</h2>
          <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
            Deep links are allowlisted and bounded. Prompt manifests expose safe structural
            metadata, not prompt text.
          </p>
        </div>

        <div class="space-y-4">
          <.workflow_state_timeline
            snapshots={@workspace.diagnostics.workflow_state_snapshots}
            tenant_id={@tenant.id}
          />
          <.prompt_manifest_panel
            :for={manifest <- @workspace.diagnostics.prompt_manifests}
            manifest={manifest}
            id_prefix={"turn-workspace-#{@workspace.turn.id}-manifest"}
            prompt_previews={@prompt_previews}
            reveal_enabled={true}
            reveal_event="reveal_prompt_preview"
          />
          <p :if={@workspace.diagnostics.prompt_manifests == []} class="text-sm text-base-content/60">
            No prompt manifest was captured for this turn.
          </p>
        </div>
      </section>

      <.safe_code_viewer
        id="turn-workspace-raw-safe"
        label="Raw safe turn metadata"
        content={@workspace.raw_safe_metadata}
        format={:json}
      />
    </Layouts.app>
    """
  end

  defp timeline_evidence_badges(event) do
    [
      {"Failure", Map.get(event, :failure_category)},
      {"Subcategory", Map.get(event, :failure_subcategory)},
      {"Retry economics", Map.get(event, :retry_economics)},
      {"Retry decision", Map.get(event, :retry_decision)},
      {"Recovery", Map.get(event, :recovery_state)}
    ]
    |> Enum.reject(fn {_label, value} -> value in [nil, "", "unavailable"] end)
  end

  attr :title, :string, required: true
  attr :empty, :string, required: true
  attr :rows, :list, required: true

  defp diagnostic_panel(assigns) do
    ~H"""
    <section class="rounded-md border border-base-300 bg-base-200/25 p-3">
      <h3 class="font-semibold">{@title}</h3>
      <div class="mt-3 space-y-2">
        <pre
          :for={row <- @rows}
          class="max-h-56 overflow-auto whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs"
        >{safe_json(row)}</pre>
        <p :if={@rows == []} class="text-sm text-base-content/60">{@empty}</p>
      </div>
    </section>
    """
  end

  defp turn_path(tenant_id, turn_id, return_to, comparison_ids) do
    query =
      %{"return_to" => return_to}
      |> maybe_put("compare", AttemptComparison.encode(comparison_ids))

    ~p"/admin/tenants/#{tenant_id}/turns/#{turn_id}?#{query}"
  end

  defp attempt_path(tenant_id, attempt_id, turn_id, return_to, comparison_ids) do
    return_path = turn_path(tenant_id, turn_id, return_to, comparison_ids)
    query = %{"return_to" => return_path}

    ~p"/admin/tenants/#{tenant_id}/attempts/#{attempt_id}?#{query}"
  end

  defp maybe_put(params, _key, nil), do: params
  defp maybe_put(params, key, value), do: Map.put(params, key, value)

  defp record_prompt_preview_reveal(socket, preview) do
    operator = socket.assigns.current_operator
    tenant = socket.assigns.tenant
    turn = socket.assigns.workspace.turn

    _ =
      Audit.record(operator, "admin.prompt_preview.reveal",
        tenant_id: tenant.id,
        target_type: "chat_turn",
        target_id: turn.id,
        metadata: %{
          attempt_id: preview.attempt_id,
          evidence_id: preview.evidence_id,
          exact: Map.get(preview, :exact?),
          layer_id: preview.layer_id,
          layer_index: preview.layer_index,
          msg_index: preview.message_index,
          preview_state: to_string(preview.state),
          preview_type: preview.preview_type,
          role: preview.role,
          sha256: preview.sha256 || preview.content_sha256,
          turn_id: turn.id
        }
      )

    :ok
  end

  defp duration_ms(nil), do: "-"
  defp duration_ms(value), do: "#{value} ms"
end
