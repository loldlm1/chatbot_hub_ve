defmodule ChatbotHubVeWeb.Admin.ChatTurnsLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id, "turn_id" => turn_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case AdminOperations.turn_audit(scope, turn_id) do
      {:ok, audit} ->
        {:ok,
         socket
         |> assign(:page_title, "Chat Turn Audit")
         |> assign(:tenant, tenant)
         |> assign(:audit, audit)}

      {:error, :not_found} ->
        raise Ecto.NoResultsError, queryable: ChatbotHubVe.Chat.Turn
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header
        title="Chat turn audit"
        subtitle={"#{@tenant.name} · #{@audit.turn.id}"}
        back={~p"/admin/tenants/#{@tenant.id}/chat-sessions/#{@audit.session.id}"}
      />

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
        <.stat label="Visible turn" value={1} />
        <.stat label="Provider requests" value={@audit.usage.provider_requests} />
        <.stat label="Input tokens" value={@audit.usage.input_tokens} />
        <.stat label="Output tokens" value={@audit.usage.output_tokens} />
        <.stat label="Estimated cost" value={format_money_micros(@audit.usage.estimated_cost_micros)} />
      </div>

      <div class="grid gap-4 lg:grid-cols-3">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Turn</h2>
          <dl class="mt-3 grid grid-cols-2 gap-2 text-sm">
            <dt class="text-base-content/60">Status</dt>
            <dd><.badge value={@audit.turn.status} /></dd>
            <dt class="text-base-content/60">Public state</dt>
            <dd>{@audit.turn.public_status}</dd>
            <dt class="text-base-content/60">Retries</dt>
            <dd>{@audit.turn.retry_count}</dd>
            <dt class="text-base-content/60">Error</dt>
            <dd>{@audit.turn.error_type || "-"}</dd>
            <dt class="text-base-content/60">Started</dt>
            <dd>{format_datetime(@audit.turn.started_at || @audit.turn.inserted_at)}</dd>
            <dt class="text-base-content/60">Deadline</dt>
            <dd>{format_datetime(@audit.turn.deadline_at)}</dd>
            <dt class="text-base-content/60">Completed</dt>
            <dd>{format_datetime(@audit.turn.completed_at)}</dd>
          </dl>
        </section>

        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Session</h2>
          <dl class="mt-3 grid grid-cols-2 gap-2 text-sm">
            <dt class="text-base-content/60">Session</dt>
            <dd>{@audit.session.id}</dd>
            <dt class="text-base-content/60">Origin</dt>
            <dd class="break-all">{@audit.session.origin || "-"}</dd>
            <dt class="text-base-content/60">Status</dt>
            <dd><.badge value={@audit.session.status} /></dd>
            <dt class="text-base-content/60">Last seen</dt>
            <dd>{format_datetime(@audit.session.last_seen_at)}</dd>
          </dl>
        </section>

        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Runtime</h2>
          <dl class="mt-3 grid grid-cols-2 gap-2 text-sm">
            <dt class="text-base-content/60">Response mode</dt>
            <dd>{runtime_response_mode(@audit)}</dd>
            <dt class="text-base-content/60">Workflow contract</dt>
            <dd>{runtime_workflow_contract(@audit)}</dd>
            <dt class="text-base-content/60">Internal phases</dt>
            <dd>{workflow_phase_path(@audit.workflow_steps, @audit.attempts)}</dd>
            <dt class="text-base-content/60">Context budget</dt>
            <dd>{runtime_context_budget(@audit)}</dd>
            <dt class="text-base-content/60">Daily cap</dt>
            <dd>{runtime_daily_cap(@audit)}</dd>
            <dt class="text-base-content/60">Evaluation runner</dt>
            <dd>{runtime_evaluation_runner(@audit)}</dd>
          </dl>
        </section>
      </div>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Workflow state</h2>
          <p class="text-xs text-base-content/60">
            Ordered compact state chain for planner, tool orchestration, and final-answer phases.
          </p>
        </div>
        <.workflow_state_timeline
          snapshots={@audit.workflow_state_snapshots}
          tenant_id={@tenant.id}
        />
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Assistant response</h2>
          <p class="text-xs text-base-content/60">
            Final stored answer for this turn, after redaction and presentation filtering.
          </p>
        </div>
        <div
          :if={@audit.assistant_message}
          class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
        >
          <div class="mb-1 flex items-center justify-between gap-2 text-xs text-base-content/60">
            <span>{@audit.assistant_message.sequence} · {@audit.assistant_message.role}</span>
            <span>{format_datetime(@audit.assistant_message.inserted_at)}</span>
          </div>
          <p class="whitespace-pre-wrap">{@audit.assistant_message.content_redacted}</p>
        </div>
        <p :if={!@audit.assistant_message} class="text-sm text-base-content/60">
          No assistant message was stored for this turn.
        </p>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Planner and workflow steps</h2>
          <p class="text-xs text-base-content/60">
            Bounded structured state only. One shopper-visible turn can contain planner, tool
            orchestration, and final-answer phases. No raw provider prompt, hidden reasoning, or
            credentials.
          </p>
        </div>
        <div class="mb-4 grid gap-3 md:grid-cols-2 xl:grid-cols-3">
          <div
            :for={step <- planner_steps(@audit.workflow_steps)}
            class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">
              Planner step {step.step_index}
            </p>
            <dl class="mt-2 grid grid-cols-2 gap-2">
              <dt class="text-base-content/60">Answer kind</dt>
              <dd>{step.metadata["answer_kind"] || "-"}</dd>
              <dt class="text-base-content/60">Needs tools</dt>
              <dd>
                {to_string(step.metadata["needs_tools"] || step.metadata["needs_tool"] || false)}
              </dd>
              <dt class="text-base-content/60">Tool plan</dt>
              <dd class="break-words">
                {tool_plan_summary(step.metadata["tool_plan"] || step.metadata["tool_goal"])}
              </dd>
              <dt class="text-base-content/60">Clarify</dt>
              <dd>{to_string(step.metadata["needs_clarification"] || false)}</dd>
              <dt class="text-base-content/60">Final effort</dt>
              <dd>{step.metadata["recommended_final_effort"] || "-"}</dd>
              <dt class="text-base-content/60">Normalized query</dt>
              <dd class="break-words">{step.metadata["normalized_query"] || "-"}</dd>
            </dl>
            <details :if={structured_value?(step.metadata["tool_plan"])} class="mt-3">
              <summary class="cursor-pointer text-xs font-semibold uppercase text-base-content/60">
                Sanitized tool plan
              </summary>
              <pre class="mt-2 overflow-x-auto whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs">{safe_json(step.metadata["tool_plan"])}</pre>
            </details>
          </div>
        </div>
        <div class="overflow-x-auto">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Step</th>
                <th>Stage</th>
                <th>Status</th>
                <th>Route</th>
                <th>Model</th>
                <th>Outcome</th>
                <th>Tokens</th>
                <th>Latency</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={step <- @audit.workflow_steps}>
                <td>{step.step_index}</td>
                <td>{step.stage}</td>
                <td><.badge value={step.status} /></td>
                <td>{step.route_id || "-"}</td>
                <td>{step.model || "-"}</td>
                <td>{step_label(step.metadata)}</td>
                <td>{workflow_step_tokens(step)}</td>
                <td>{workflow_step_latency(step)}</td>
              </tr>
              <tr :if={@audit.workflow_steps == []}>
                <td colspan="8" class="text-base-content/60">
                  No durable workflow steps for this turn.
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <div :if={tool_steps(@audit.workflow_steps) != []} class="mt-4 space-y-3">
          <div
            :for={step <- tool_steps(@audit.workflow_steps)}
            class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
          >
            <div class="flex flex-wrap items-center justify-between gap-2">
              <p class="font-medium">Tool step {step.step_index}</p>
              <p class="text-xs text-base-content/60">
                {step.metadata["candidate_count"] || 0} candidates · {step.metadata[
                  "failed_tool_count"
                ] || 0} failed
              </p>
            </div>
            <pre class="mt-3 overflow-x-auto whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs">{safe_json(step.metadata["tool_results"] || [])}</pre>
          </div>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Exact safe prompt manifests</h2>
          <p class="text-xs text-base-content/60">
            Sanitized application-built context captured at request time for historical audit.
          </p>
        </div>
        <div class="space-y-4">
          <div
            :for={manifest <- @audit.context_manifests}
            class="rounded-md border border-base-300 bg-base-200/20 p-3 text-sm"
          >
            <div class="flex flex-wrap items-center justify-between gap-2">
              <p class="font-medium">
                {manifest.workflow_phase} · attempt {manifest.llm_attempt_id}
              </p>
              <p class="text-xs text-base-content/60">
                {manifest.input_message_count} messages · {manifest.input_token_estimate} estimated tokens
              </p>
            </div>
            <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-4">
              <div>
                <dt class="text-base-content/60">Transcript range</dt>
                <dd>{manifest_range(manifest.transcript_range)}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Summary</dt>
                <dd>{manifest.summary_snapshot["id"] || "-"}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Recall</dt>
                <dd>{manifest.recall["status"] || "disabled"}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Prompt kind</dt>
                <dd>{manifest.metadata["prompt_kind"] || "-"}</dd>
              </div>
            </dl>
            <details class="mt-3">
              <summary class="cursor-pointer text-xs font-semibold uppercase text-base-content/60">
                Layers
              </summary>
              <div class="mt-3 space-y-3">
                <div
                  :for={layer <- manifest.layers}
                  class="rounded-md border border-base-300 bg-base-100 p-3"
                >
                  <div class="mb-2 flex items-center justify-between gap-2 text-xs">
                    <span class="font-semibold uppercase text-base-content/60">{layer["name"]}</span>
                    <span class="font-mono">{layer["token_estimate"] || 0} tokens</span>
                  </div>
                  <div class="space-y-2">
                    <div :for={message <- layer["messages"] || []}>
                      <p class="text-xs text-base-content/60">{message["role"]}</p>
                      <pre class="whitespace-pre-wrap rounded-md bg-base-200/40 p-2 text-xs">{message["content"]}</pre>
                    </div>
                  </div>
                </div>
              </div>
            </details>
          </div>
          <p :if={@audit.context_manifests == []} class="text-sm text-base-content/60">
            No request-time prompt manifest was stored for this turn.
          </p>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Structured output JSON</h2>
          <p class="text-xs text-base-content/60">
            Sanitized planner and final-answer JSON captured after provider response validation.
          </p>
        </div>
        <div class="space-y-3">
          <details
            :for={audit <- @audit.structured_output_audits}
            class="rounded-md border border-base-300 bg-base-200/20 p-3 text-sm"
          >
            <summary class="cursor-pointer font-medium">
              {audit.workflow_phase} · attempt {audit.llm_attempt_id} · {audit.parse_status}
            </summary>
            <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-4">
              <div>
                <dt class="text-base-content/60">Schema</dt>
                <dd>{structured_audit_schema(audit)}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Output</dt>
                <dd>{short_sha(audit.output_sha256) || "-"}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Contract</dt>
                <dd>{audit.contract_failure || "-"}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Expires</dt>
                <dd>{format_datetime(audit.expires_at)}</dd>
              </div>
            </dl>
            <pre class="mt-3 overflow-x-auto whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs">{safe_json(audit.output_redacted)}</pre>
            <pre
              :if={audit.output_redacted == %{} and audit.output_excerpt_redacted}
              class="mt-3 whitespace-pre-wrap rounded-md bg-base-100 p-3 text-xs"
            >{audit.output_excerpt_redacted}</pre>
          </details>
          <p :if={@audit.structured_output_audits == []} class="text-sm text-base-content/60">
            No structured output JSON was captured for this turn.
          </p>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Native tool loop</h2>
          <p class="text-xs text-base-content/60">
            Sanitized semantic tool-loop conclusions retained for seven days.
          </p>
        </div>
        <div class="space-y-3">
          <details
            :for={audit <- @audit.tool_loop_audits}
            class="rounded-md border border-base-300 bg-base-200/20 p-3 text-sm"
          >
            <summary class="cursor-pointer font-medium">
              {audit.workflow_phase} · attempt {audit.llm_attempt_id} · round {audit.native_tool_round}
            </summary>
            <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-4">
              <div>
                <dt class="text-base-content/60">Evidence</dt>
                <dd>{audit.evidence_status || "-"}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Tools</dt>
                <dd>{tool_names_label(audit.tool_names)}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Conclusion</dt>
                <dd>{short_sha(audit.conclusion_sha256) || "-"}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Expires</dt>
                <dd>{format_datetime(audit.expires_at)}</dd>
              </div>
            </dl>
            <pre
              :if={audit.conclusion_redacted}
              class="mt-3 whitespace-pre-wrap rounded-md bg-base-100 p-3 text-xs"
            >{audit.conclusion_redacted}</pre>
            <pre class="mt-3 overflow-x-auto whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs">{safe_json(audit.summary_redacted)}</pre>
          </details>
          <p :if={@audit.tool_loop_audits == []} class="text-sm text-base-content/60">
            No native tool-loop conclusion was captured for this turn.
          </p>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Linked sanitized context</h2>
          <p class="text-xs text-base-content/60">
            Messages stored for this session up to the user turn. Sensitive patterns are sanitized.
          </p>
        </div>
        <div class="space-y-2">
          <div
            :for={message <- @audit.context_messages}
            class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
          >
            <div class="mb-1 flex items-center justify-between gap-2 text-xs text-base-content/60">
              <span>{message.sequence} · {message.role}</span>
              <span>{format_datetime(message.inserted_at)}</span>
            </div>
            <p class="whitespace-pre-wrap">{message.content_redacted}</p>
          </div>
        </div>
      </section>

      <div class="grid gap-4 lg:grid-cols-2">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Compact summary</h2>
          <div :if={@audit.current_summary} class="mt-3 text-sm">
            <dl class="mb-3 grid grid-cols-2 gap-2">
              <dt class="text-base-content/60">Source</dt>
              <dd>{@audit.current_summary.provider}/{@audit.current_summary.model}</dd>
              <dt class="text-base-content/60">Reason</dt>
              <dd>{@audit.current_summary.reason}</dd>
              <dt class="text-base-content/60">Source messages</dt>
              <dd>{@audit.current_summary.source_message_count}</dd>
              <dt class="text-base-content/60">Summary tokens</dt>
              <dd>{@audit.current_summary.summary_token_estimate}</dd>
            </dl>
            <p class="whitespace-pre-wrap rounded-md bg-base-200/40 p-3">
              {@audit.current_summary.summary_text_redacted}
            </p>
          </div>
          <p :if={!@audit.current_summary} class="mt-3 text-sm text-base-content/60">
            No compact summary was active for this session.
          </p>
        </section>

        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Retrieved and rendered products</h2>
          <div class="mt-3 space-y-3 text-sm">
            <div :for={trace <- @audit.retrieval_traces}>
              <p class="font-medium">{trace.id}</p>
              <p class="text-base-content/60">
                {trace.retrieval_mode} · {trace.result_count} results · live facts {trace.live_facts_status}
              </p>
              <p class="mt-1 whitespace-pre-wrap">{trace.query_redacted}</p>
            </div>
            <div :if={@audit.retrieval_traces == []} class="text-base-content/60">
              No retrieval trace linked to this turn.
            </div>
            <pre class="overflow-x-auto whitespace-pre-wrap break-words rounded-md bg-base-200/50 p-3 text-xs">{safe_json(@audit.rendered_grounding)}</pre>
          </div>
        </section>
      </div>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">LLM attempts</h2>
          <p class="text-xs text-base-content/60">
            Provider diagnostics, tokens, and costs for this user turn.
          </p>
        </div>
        <div class="overflow-x-auto">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>ID</th>
                <th>Phase</th>
                <th>Route</th>
                <th>Provider</th>
                <th>Model</th>
                <th>Status</th>
                <th>Error</th>
                <th>Diagnostics</th>
                <th>Provider ID</th>
                <th>Gap</th>
                <th>Retry</th>
                <th>Messages</th>
                <th>Tokens</th>
                <th>Cost</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={attempt <- @audit.attempts}>
                <td>
                  <.link
                    navigate={~p"/admin/tenants/#{@tenant.id}/llm-attempts/#{attempt.id}"}
                    class="link link-primary"
                  >
                    {attempt.id}
                  </.link>
                </td>
                <td>{attempt.workflow_phase || "-"}</td>
                <td>{attempt.route_id || "-"}</td>
                <td>{attempt.provider}</td>
                <td>{attempt.model}</td>
                <td><.badge value={attempt.status} /></td>
                <td>{attempt_error_label(attempt)}</td>
                <td class="max-w-sm">
                  <p class="text-xs">{attempt_contract_diagnostics(attempt)}</p>
                  <p
                    :if={attempt_contract_excerpt(attempt)}
                    class="mt-1 max-w-sm whitespace-pre-wrap break-words text-xs text-base-content/60"
                  >
                    {attempt_contract_excerpt(attempt)}
                  </p>
                </td>
                <td class="max-w-48 truncate" title={provider_correlation_title(attempt)}>
                  {provider_correlation_id(attempt)}
                </td>
                <td>{provider_pacing_label(attempt)}</td>
                <td>{provider_retry_label(attempt)}</td>
                <td>{attempt.input_message_count}</td>
                <td>{(attempt.input_tokens || 0) + (attempt.output_tokens || 0)}</td>
                <td>{format_money_micros(attempt.estimated_cost_micros || 0)}</td>
              </tr>
              <tr :if={@audit.attempts == []}>
                <td colspan="14" class="text-base-content/60">No attempts linked to this turn.</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Provider path audit</h2>
          <p class="text-xs text-base-content/60">
            Short-lived provider/model pass-fail events retained for route quality analysis.
          </p>
        </div>
        <div class="grid gap-4 lg:grid-cols-2">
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
                  <th>Avg latency</th>
                  <th>Failed cost</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={row <- @audit.provider_path_statistics}>
                  <td>{row.provider}</td>
                  <td>{row.requested_model}</td>
                  <td>{row.openrouter_provider_name || "-"}</td>
                  <td><.badge value={row.path_status} /></td>
                  <td>{row.failure_category || "-"}</td>
                  <td>{row.count}</td>
                  <td>{row.retry_count || 0}</td>
                  <td>{format_average_latency(row.average_latency_ms)}</td>
                  <td>{format_money_micros(row.failed_estimated_cost_micros || 0)}</td>
                </tr>
                <tr :if={@audit.provider_path_statistics == []}>
                  <td colspan="9" class="text-base-content/60">
                    No provider path statistics yet.
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Attempt</th>
                  <th>Phase</th>
                  <th>Path</th>
                  <th>Status</th>
                  <th>HTTP</th>
                  <th>Failure</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={event <- @audit.provider_path_events}>
                  <td>{event.llm_attempt_id}</td>
                  <td>{event.workflow_phase}</td>
                  <td>{provider_path_label(event)}</td>
                  <td><.badge value={event.path_status} /></td>
                  <td>{event.openrouter_status || "-"}</td>
                  <td>{provider_path_failure(event)}</td>
                </tr>
                <tr :if={@audit.provider_path_events == []}>
                  <td colspan="6" class="text-base-content/60">
                    No provider path events linked to this turn.
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Hub runtime diagnostics</h2>
          <p class="text-xs text-base-content/60">
            Worker-level Hub failures and non-fatal Hub warnings. If this is empty, check LLM
            attempts for provider-side failures such as receive timeouts.
          </p>
        </div>
        <div class="overflow-x-auto">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Origin</th>
                <th>State</th>
                <th>Job</th>
                <th>Attempt</th>
                <th>Stage</th>
                <th>Error</th>
                <th>At</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={diagnostic <- @audit.runtime_diagnostics}>
                <td>{runtime_origin_label(diagnostic.origin)}</td>
                <td><.badge value={diagnostic.state} /></td>
                <td>{diagnostic.job_id || "-"}</td>
                <td>{runtime_attempt_label(diagnostic)}</td>
                <td>{diagnostic.stage || "-"}</td>
                <td class="max-w-xl whitespace-pre-wrap">{diagnostic.latest_error || "-"}</td>
                <td>{format_datetime(diagnostic.attempted_at || diagnostic.inserted_at)}</td>
              </tr>
              <tr :if={@audit.runtime_diagnostics == []}>
                <td colspan="7" class="text-base-content/60">
                  No Hub runtime diagnostics for this turn.
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.app>
    """
  end

  defp step_label(metadata) when is_map(metadata) do
    [
      metadata["answer_kind"],
      metadata["normalized_query"],
      tool_plan_summary(metadata["tool_plan"] || metadata["tool_goal"]),
      metadata["final_effort"],
      metadata["reason"],
      metadata["error_type"]
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.reject(&(&1 == "none"))
    |> Enum.join(" · ")
    |> case do
      "" -> "-"
      value -> value
    end
  end

  defp step_label(_metadata), do: "-"

  defp workflow_step_tokens(%{metadata: metadata} = step) when is_map(metadata) do
    if planner_only_step?(metadata) do
      "skipped"
    else
      (step.input_tokens || 0) + (step.output_tokens || 0)
    end
  end

  defp workflow_step_tokens(%{input_tokens: input, output_tokens: output}),
    do: (input || 0) + (output || 0)

  defp workflow_step_tokens(_step), do: "-"

  defp workflow_step_latency(%{metadata: metadata} = step) when is_map(metadata) do
    if planner_only_step?(metadata), do: "skipped", else: "#{step.latency_ms || "-"} ms"
  end

  defp workflow_step_latency(%{latency_ms: latency_ms}), do: "#{latency_ms || "-"} ms"
  defp workflow_step_latency(_step), do: "-"

  defp planner_only_step?(metadata) when is_map(metadata) do
    metadata["reason"] == "planner_only" or metadata["final_effort"] == "planner_only"
  end

  defp tool_plan_summary(nil), do: "-"
  defp tool_plan_summary(""), do: "-"

  defp tool_plan_summary(tool_plan) when is_binary(tool_plan), do: tool_plan

  defp tool_plan_summary(tool_plan) when is_list(tool_plan) do
    tool_names =
      tool_plan
      |> Enum.map(&tool_plan_item_name/1)
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.uniq()

    count = length(tool_plan)
    count_label = "#{count} planned #{pluralize(count, "tool", "tools")}"

    case tool_names do
      [] -> count_label
      names -> "#{Enum.join(names, ", ")} · #{count_label}"
    end
  end

  defp tool_plan_summary(tool_plan) when is_map(tool_plan) do
    tool_plan
    |> tool_plan_item_name()
    |> case do
      nil -> "1 planned tool"
      "" -> "1 planned tool"
      name -> "#{name} · 1 planned tool"
    end
  end

  defp tool_plan_summary(value), do: value |> inspect() |> String.slice(0, 160)

  defp tool_plan_item_name(%{"tool" => name}) when is_binary(name), do: name
  defp tool_plan_item_name(%{tool: name}) when is_binary(name), do: name
  defp tool_plan_item_name(%{"name" => name}) when is_binary(name), do: name
  defp tool_plan_item_name(%{name: name}) when is_binary(name), do: name
  defp tool_plan_item_name(_item), do: nil

  defp structured_value?(value), do: is_map(value) or is_list(value)

  defp pluralize(1, singular, _plural), do: singular
  defp pluralize(_count, _singular, plural), do: plural

  defp attempt_error_label(attempt) do
    first_present([
      Map.get(attempt, :failure_category),
      Map.get(attempt, :contract_failure),
      Map.get(attempt, :error_type)
    ])
  end

  defp attempt_contract_diagnostics(attempt) do
    [
      contract_failure_label(attempt),
      diagnostic_item("pos", Map.get(attempt, :json_error_position)),
      diagnostic_item("token", Map.get(attempt, :json_error_token)),
      diagnostic_item("len", Map.get(attempt, :planner_output_length)),
      diagnostic_item("sha", short_planner_output_hash(attempt)),
      diagnostic_item("parse", Map.get(attempt, :response_parse_error)),
      diagnostic_item("finish", Map.get(attempt, :finish_reason)),
      diagnostic_item("candidate", route_candidate_label(attempt)),
      diagnostic_item("retry_budget", retry_budget_label(attempt)),
      diagnostic_item("retry_decision", Map.get(attempt, :response_retry_decision)),
      diagnostic_item("choices", Map.get(attempt, :choice_count)),
      diagnostic_item("content", message_content_label(attempt)),
      diagnostic_item("reasoning_shape", message_reasoning_label(attempt)),
      diagnostic_item("refusal", refusal_label(attempt)),
      structured_contract_label(attempt),
      diagnostic_item("schema", structured_schema_label(attempt)),
      diagnostic_item("bytes", Map.get(attempt, :structured_output_schema_bytes)),
      diagnostic_item("response_format", Map.get(attempt, :response_format_sent)),
      diagnostic_item("structured_outputs", Map.get(attempt, :structured_outputs_sent)),
      diagnostic_item("tools", Map.get(attempt, :tools_sent)),
      diagnostic_item("tool_choice", Map.get(attempt, :tool_choice_value)),
      diagnostic_item("native_round", Map.get(attempt, :native_tool_round)),
      diagnostic_item("native_status", Map.get(attempt, :native_tool_status)),
      diagnostic_item("require_params", Map.get(attempt, :provider_require_parameters)),
      diagnostic_item("reasoning", structured_reasoning_label(attempt))
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
    |> case do
      "" -> "-"
      value -> value
    end
  end

  defp contract_failure_label(%{contract_failure: failure})
       when is_binary(failure) and failure != "",
       do: "contract=#{failure}"

  defp contract_failure_label(_attempt), do: nil

  defp route_candidate_label(%{
         route_candidate_role: role,
         route_candidate_index: index,
         route_candidate_provider_strategy: strategy
       }) do
    [role, index, strategy]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> nil
      values -> Enum.join(values, "/")
    end
  end

  defp route_candidate_label(_attempt), do: nil

  defp retry_budget_label(%{
         llm_response_retry_budget: budget,
         llm_response_retry_remaining: remaining
       })
       when budget not in [nil, ""] do
    "#{remaining || 0}/#{budget}"
  end

  defp retry_budget_label(_attempt), do: nil

  defp attempt_contract_excerpt(%{planner_output_excerpt_redacted: excerpt})
       when is_binary(excerpt) and excerpt != "",
       do: excerpt

  defp attempt_contract_excerpt(_attempt), do: nil

  defp diagnostic_item(_label, value) when value in [nil, ""], do: nil
  defp diagnostic_item(label, value), do: "#{label}=#{value}"

  defp short_planner_output_hash(%{planner_output_sha256: sha})
       when is_binary(sha) and sha != "",
       do: String.slice(sha, 0, 12)

  defp short_planner_output_hash(_attempt), do: nil

  defp structured_contract_label(%{structured_output_requested: requested} = attempt) do
    if requested in [nil, ""] do
      nil
    else
      case {truthy?(requested), truthy?(Map.get(attempt, :structured_output_strict))} do
        {true, true} -> "structured=strict"
        {true, false} -> "structured=non_strict"
        {false, _strict?} -> "structured=false"
      end
    end
  end

  defp structured_contract_label(_attempt), do: nil

  defp structured_schema_label(%{
         structured_output_schema_name: name,
         structured_output_schema_sha256: sha
       }) do
    short = short_sha(sha)

    cond do
      is_binary(name) and name != "" and is_binary(short) -> "#{name}@#{short}"
      is_binary(name) and name != "" -> name
      is_binary(short) -> short
      true -> nil
    end
  end

  defp structured_schema_label(_attempt), do: nil

  defp structured_audit_schema(%{schema_name: name, schema_sha256: sha}) do
    short = short_sha(sha)

    cond do
      is_binary(name) and name != "" and is_binary(short) -> "#{name}@#{short}"
      is_binary(name) and name != "" -> name
      is_binary(short) -> short
      true -> "-"
    end
  end

  defp structured_reasoning_label(attempt) do
    [
      reasoning_enabled_label(Map.get(attempt, :reasoning_enabled)),
      Map.get(attempt, :reasoning_effort),
      Map.get(attempt, :reasoning_format),
      reasoning_exclude_label(Map.get(attempt, :reasoning_exclude)),
      Map.get(attempt, :reasoning_policy)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> nil
      values -> Enum.join(values, "/")
    end
  end

  defp message_content_label(%{
         message_content_type: type,
         message_content_length: length
       }) do
    cond do
      type in [nil, ""] -> nil
      length in [nil, ""] -> type
      true -> "#{type}:#{length}"
    end
  end

  defp message_content_label(_attempt), do: nil

  defp message_reasoning_label(%{
         message_reasoning_type: type,
         message_reasoning_length: length,
         message_reasoning_details_count: details_count
       }) do
    [
      content_shape_label(type, length),
      reasoning_details_label(details_count)
    ]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      values -> Enum.join(values, "/")
    end
  end

  defp message_reasoning_label(_attempt), do: nil

  defp content_shape_label(type, length) do
    cond do
      type in [nil, ""] -> nil
      length in [nil, ""] -> type
      true -> "#{type}:#{length}"
    end
  end

  defp reasoning_details_label(count) when count in [nil, "", "0", 0], do: nil
  defp reasoning_details_label(count), do: "details:#{count}"

  defp reasoning_enabled_label(value) when value in [true, "true"], do: "enabled"
  defp reasoning_enabled_label(value) when value in [false, "false"], do: "disabled"
  defp reasoning_enabled_label(_value), do: nil

  defp reasoning_exclude_label(value) when value in [true, "true"], do: "exclude"
  defp reasoning_exclude_label(_value), do: nil

  defp refusal_label(%{message_refusal_present: value}) when value in [true, "true"],
    do: "present"

  defp refusal_label(_attempt), do: nil

  defp short_sha(sha) when is_binary(sha) and sha != "", do: String.slice(sha, 0, 12)
  defp short_sha(_sha), do: nil

  defp tool_names_label(names) when is_list(names) do
    names
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "-"
      values -> Enum.join(values, ", ")
    end
  end

  defp tool_names_label(_names), do: "-"

  defp truthy?(value), do: value in [true, "true"]

  defp provider_path_label(event) do
    [
      event.openrouter_provider_name || event.provider,
      event.openrouter_model_permaslug || event.response_model || event.requested_model,
      event.openrouter_endpoint_id
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "-"
      values -> Enum.join(values, " / ")
    end
  end

  defp provider_path_failure(event) do
    first_present([
      event.failure_category,
      event.contract_failure,
      event.error_type
    ])
  end

  defp format_average_latency(nil), do: "-"
  defp format_average_latency(value), do: "#{value} ms"

  defp runtime_response_mode(audit) do
    if Enum.any?(audit.attempts, &live_attempt?/1), do: "Live routes", else: "Demo/fake"
  end

  defp live_attempt?(%{route_id: route_id}) when is_binary(route_id) and route_id != "", do: true
  defp live_attempt?(%{provider: provider}) when provider not in [nil, "fake"], do: true
  defp live_attempt?(_attempt), do: false

  defp runtime_workflow_contract(audit) do
    first_present([
      audit.turn.metadata["workflow_contract"],
      first_step_metadata(audit.workflow_steps, "workflow_contract"),
      first_attempt_value(audit.attempts, :workflow_contract)
    ])
  end

  defp runtime_context_budget(audit) do
    first_present([
      audit.turn.metadata["prompt_budget_mode"],
      audit.session.metadata["prompt_budget_mode"],
      first_attempt_value(audit.attempts, :prompt_budget_mode),
      first_manifest_value(audit.context_manifests, ["metadata", "prompt_budget_mode"])
    ])
  end

  defp runtime_daily_cap(audit) do
    first_present([
      audit.turn.metadata["daily_attempt_limit"],
      audit.session.metadata["daily_attempt_limit"]
    ])
  end

  defp runtime_evaluation_runner(audit) do
    first_present([
      audit.turn.metadata["evaluation_runner"],
      audit.session.metadata["evaluation_runner"]
    ])
  end

  defp first_step_metadata(workflow_steps, key) do
    Enum.find_value(workflow_steps, fn step ->
      case step.metadata do
        %{} = metadata -> metadata[key]
        _other -> nil
      end
    end)
  end

  defp first_attempt_value(attempts, key) do
    Enum.find_value(attempts, &Map.get(&1, key))
  end

  defp first_manifest_value(manifests, path) do
    Enum.find_value(manifests, &get_in(&1, path))
  end

  defp first_present(values) do
    Enum.find_value(values, fn
      value when is_binary(value) and value != "" -> value
      value when is_integer(value) -> value
      _other -> nil
    end) || "-"
  end

  defp planner_steps(workflow_steps) do
    Enum.filter(workflow_steps, &(&1.stage == "planner"))
  end

  defp workflow_phase_path(workflow_steps, attempts) do
    phases =
      workflow_steps
      |> Enum.map(&workflow_step_phase/1)
      |> Enum.reject(&(&1 in [nil, ""]))

    phases =
      case phases do
        [] ->
          attempts
          |> Enum.map(&Map.get(&1, :workflow_phase))
          |> Enum.map(&workflow_attempt_phase/1)
          |> Enum.reject(&(&1 in [nil, ""]))

        phases ->
          phases
      end

    phases
    |> Enum.uniq()
    |> case do
      [] -> "-"
      values -> Enum.join(values, " -> ")
    end
  end

  defp workflow_step_phase(%{stage: "tool"}), do: "tool orchestrator"
  defp workflow_step_phase(%{stage: stage}) when is_binary(stage), do: stage
  defp workflow_step_phase(_step), do: nil

  defp workflow_attempt_phase("tool"), do: "tool orchestrator"
  defp workflow_attempt_phase(phase) when is_binary(phase), do: phase
  defp workflow_attempt_phase(_phase), do: nil

  defp tool_steps(workflow_steps) do
    workflow_steps
    |> Enum.filter(&(&1.stage == "tool"))
    |> Enum.filter(&(Map.get(&1.metadata || %{}, "tool_results") not in [nil, []]))
  end

  defp runtime_origin_label("hub_runtime_job"), do: "Hub job"
  defp runtime_origin_label("hub_runtime_warning"), do: "Hub warning"
  defp runtime_origin_label(origin), do: origin

  defp runtime_attempt_label(%{attempt: nil}), do: "-"
  defp runtime_attempt_label(%{attempt: attempt, max_attempts: max}), do: "#{attempt}/#{max}"

  defp provider_correlation_id(%{provider_correlation: %{} = correlation}) do
    correlation["generation_id"] ||
      correlation["body_id"] ||
      first_header_value(correlation["id_headers"]) ||
      if(correlation["received"] == false, do: "no provider receipt", else: "-")
  end

  defp provider_correlation_id(_attempt), do: "-"

  defp provider_correlation_title(%{provider_correlation: %{} = correlation} = attempt) do
    [
      "status=#{correlation["http_status"] || "-"}",
      "received=#{correlation["received"]}",
      "elapsed=#{correlation["hub_elapsed_ms"] || "-"}ms",
      openrouter_provider_title(Map.get(attempt, :openrouter))
    ]
    |> Enum.reject(&(&1 in [nil, "", "-"]))
    |> Enum.join(" · ")
  end

  defp provider_correlation_title(_attempt), do: "-"

  defp openrouter_provider_title(%{"providers" => providers}) when is_list(providers) do
    providers
    |> Enum.map(fn provider ->
      [
        provider["provider_name"],
        provider["status"],
        provider["latency"] && "#{provider["latency"]}ms"
      ]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join("/")
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" · ")
    |> case do
      "" -> "-"
      value -> value
    end
  end

  defp openrouter_provider_title(_openrouter), do: "-"

  defp first_header_value(headers) when is_list(headers) do
    headers
    |> Enum.find_value(fn
      %{"value" => value} when is_binary(value) and value != "" -> value
      _other -> nil
    end)
  end

  defp first_header_value(_headers), do: nil

  defp provider_pacing_label(%{provider_pacing: %{"wait_ms" => wait_ms}})
       when is_integer(wait_ms) do
    "#{wait_ms} ms"
  end

  defp provider_pacing_label(_attempt), do: "-"

  defp provider_retry_label(%{provider_retry: %{"cooldown_ms" => cooldown_ms}})
       when is_integer(cooldown_ms) do
    "#{cooldown_ms} ms"
  end

  defp provider_retry_label(%{provider_retry: %{"retry_after_ms" => retry_after_ms}})
       when is_integer(retry_after_ms) do
    "#{retry_after_ms} ms"
  end

  defp provider_retry_label(_attempt), do: "-"

  defp manifest_range(%{"start_sequence" => first, "end_sequence" => last}),
    do: "#{first}-#{last}"

  defp manifest_range(_range), do: "-"
end
