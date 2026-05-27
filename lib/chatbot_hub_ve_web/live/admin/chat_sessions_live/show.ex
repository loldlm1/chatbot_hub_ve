defmodule ChatbotHubVeWeb.Admin.ChatSessionsLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id, "session_id" => session_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case AdminOperations.chat_session_audit(scope, session_id) do
      {:ok, audit} ->
        {:ok,
         socket
         |> assign(:page_title, "Chat Session Audit")
         |> assign(:tenant, tenant)
         |> assign(:audit, audit)}

      {:error, :not_found} ->
        raise Ecto.NoResultsError, queryable: ChatbotHubVe.Chat.Session
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header
        title="Chat session audit"
        subtitle={"#{@tenant.name} · #{@audit.session.id}"}
        back={~p"/admin/tenants/#{@tenant.id}/activity"}
      />

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
        <.stat label="Visible turns" value={@audit.analytics.total_turns} />
        <.stat label="Messages" value={@audit.analytics.total_messages} />
        <.stat label="Provider requests" value={@audit.analytics.provider_requests} />
        <.stat
          label="Total tokens"
          value={@audit.analytics.input_tokens + @audit.analytics.output_tokens}
        />
        <.stat
          label="Estimated cost"
          value={format_money_micros(@audit.analytics.estimated_cost_micros)}
        />
      </div>

      <div class="grid gap-4 lg:grid-cols-4">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Session</h2>
          <dl class="mt-3 grid grid-cols-2 gap-2 text-sm">
            <dt class="text-base-content/60">Status</dt>
            <dd><.badge value={@audit.session.status} /></dd>
            <dt class="text-base-content/60">Origin</dt>
            <dd class="break-all">{@audit.session.origin || "-"}</dd>
            <dt class="text-base-content/60">Inserted</dt>
            <dd>{format_datetime(@audit.session.inserted_at)}</dd>
            <dt class="text-base-content/60">Last seen</dt>
            <dd>{format_datetime(@audit.session.last_seen_at)}</dd>
          </dl>
        </section>

        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Failure summary</h2>
          <div class="mt-3 space-y-2 text-sm">
            <p :for={{category, count} <- @audit.failure_summary}>
              <span class="font-medium">{category}</span>
              <span class="text-base-content/60">· {count}</span>
            </p>
            <p :if={@audit.failure_summary == %{}} class="text-base-content/60">
              No failed provider attempts recorded for this chat.
            </p>
          </div>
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

        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Context budget</h2>
          <dl class="mt-3 grid grid-cols-2 gap-2 text-sm">
            <dt class="text-base-content/60">Mode</dt>
            <dd>{@audit.context_budget.budget_mode}</dd>
            <dt class="text-base-content/60">Active prompt estimate</dt>
            <dd>{@audit.context_budget.total_input_tokens_estimate} tokens</dd>
            <dt class="text-base-content/60">Retained transcript</dt>
            <dd>
              {@audit.compaction_audit.retained_message_count} messages · {@audit.compaction_audit.retained_transcript_tokens} tokens
            </dd>
            <dt class="text-base-content/60">Active transcript</dt>
            <dd>
              {@audit.compaction_audit.active_message_count} messages · {@audit.compaction_audit.active_transcript_tokens} tokens
            </dd>
            <dt class="text-base-content/60">Compaction decision</dt>
            <dd>{compaction_decision_label(@audit.compaction_audit.decision)}</dd>
            <dt class="text-base-content/60">Target</dt>
            <dd>{@audit.context_budget.target_input_tokens}</dd>
            <dt class="text-base-content/60">Compacts at</dt>
            <dd>{@audit.context_budget.session_compaction_min_tokens}</dd>
            <dt class="text-base-content/60">Forces at</dt>
            <dd>{@audit.context_budget.session_compaction_max_tokens}</dd>
            <dt class="text-base-content/60">Hard cap</dt>
            <dd>{@audit.context_budget.hard_input_cap_tokens}</dd>
          </dl>
          <p class="mt-4 border-t border-base-300 pt-3 text-xs text-base-content/60">
            Retained transcript is the sanitized chat message window. Conversation memory is a
            separate bounded state source. Active prompt estimate is the next-request total across
            system, expertise, summary, memory, active transcript, and any other listed sources.
          </p>
          <div class="mt-4 space-y-2 border-t border-base-300 pt-3 text-xs">
            <div
              :for={source <- context_sources(@audit.context_budget.sources)}
              class="flex items-center justify-between gap-3"
            >
              <span class="text-base-content/60">{source.label}</span>
              <span class="font-mono">{source.tokens}</span>
            </div>
          </div>
        </section>
      </div>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Conversation memory</h2>
          <p class="text-xs text-base-content/60">
            Deterministic, bounded state rebuilt from redacted messages and validated metadata.
          </p>
        </div>
        <div :if={@audit.memory} class="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
          <.memory_field label="Active intent" value={@audit.memory.active_intent} />
          <.memory_field label="Last normalized" value={@audit.memory.normalized_intent} />
          <.memory_field
            label="Clarifications"
            value={to_string(@audit.memory.clarification_count)}
          />
          <.memory_list
            label="Active constraints"
            items={@audit.memory.known_constraints}
            field="value"
          />
          <.memory_list label="Prior topics" items={@audit.memory.prior_topics} field="intent" />
          <.memory_list label="Durable facts" items={@audit.memory.durable_facts} field="value" />
          <.memory_list
            label="Unresolved questions"
            items={@audit.memory.unresolved_questions}
            field="question"
          />
          <.memory_list
            label="Active product context"
            items={@audit.memory.active_product_context}
            field="title"
          />
          <.memory_list
            label="Prior product context"
            items={@audit.memory.prior_product_context}
            field="title"
          />
          <.memory_list label="Products" items={@audit.memory.products_discussed} field="title" />
          <.memory_list
            label="Negative findings"
            items={@audit.memory.negative_catalog_findings}
            field="query"
          />
        </div>
        <p :if={!@audit.memory} class="text-sm text-base-content/60">
          No memory row has been created for this chat yet.
        </p>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Compact summary window</h2>
          <p class="text-xs text-base-content/60">
            Current redacted summary plus the source message window it replaced in active context.
          </p>
        </div>
        <div :if={@audit.current_summary} class="grid gap-4 lg:grid-cols-3">
          <dl class="grid grid-cols-2 gap-2 text-sm lg:col-span-1">
            <dt class="text-base-content/60">Status</dt>
            <dd><.badge value={@audit.current_summary.status} /></dd>
            <dt class="text-base-content/60">Budget</dt>
            <dd>{@audit.current_summary.metadata["prompt_budget_mode"] || "-"}</dd>
            <dt class="text-base-content/60">Contract</dt>
            <dd>{@audit.current_summary.metadata["summary_contract_version"] || "legacy"}</dd>
            <dt class="text-base-content/60">Degraded</dt>
            <dd>{if @audit.current_summary.metadata["local_fallback"], do: "yes", else: "no"}</dd>
            <dt class="text-base-content/60">Reason</dt>
            <dd>{@audit.current_summary.reason}</dd>
            <dt class="text-base-content/60">Source range</dt>
            <dd>{summary_range(@audit.current_summary)}</dd>
            <dt class="text-base-content/60">Source messages</dt>
            <dd>{@audit.current_summary.source_message_count}</dd>
            <dt class="text-base-content/60">Source tokens</dt>
            <dd>{@audit.current_summary.source_token_estimate}</dd>
            <dt class="text-base-content/60">Summary tokens</dt>
            <dd>{@audit.current_summary.summary_token_estimate}</dd>
            <dt class="text-base-content/60">Compression</dt>
            <dd>{compression_ratio(@audit.current_summary)}</dd>
            <dt class="text-base-content/60">Source</dt>
            <dd class="break-all">
              {@audit.current_summary.provider}/{@audit.current_summary.model}
            </dd>
          </dl>
          <div class="space-y-3 lg:col-span-2">
            <p class="whitespace-pre-wrap rounded-md bg-base-200/40 p-3 text-sm">
              {@audit.current_summary.summary_text_redacted}
            </p>
            <div
              :if={structured_summary_sections(@audit.current_summary) != []}
              class="grid gap-2 md:grid-cols-2"
            >
              <div
                :for={section <- structured_summary_sections(@audit.current_summary)}
                class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
              >
                <p class="text-xs font-semibold uppercase text-base-content/60">
                  {section.label}
                </p>
                <p :if={is_binary(section.value)} class="mt-1 whitespace-pre-wrap">
                  {section.value}
                </p>
                <div :if={is_list(section.value)} class="mt-2 flex flex-wrap gap-1">
                  <span
                    :for={item <- section.value}
                    class="rounded-full bg-base-100 px-2 py-1 text-xs text-base-content/80"
                  >
                    {item}
                  </span>
                  <span :if={section.value == []} class="text-base-content/60">-</span>
                </div>
              </div>
            </div>
          </div>
        </div>
        <p :if={!@audit.current_summary} class="text-sm text-base-content/60">
          No compact summary is active for this chat yet.
        </p>

        <div class="mt-4 overflow-x-auto">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Status</th>
                <th>Reason</th>
                <th>Contract</th>
                <th>Budget</th>
                <th>Range</th>
                <th>Source</th>
                <th>Summary</th>
                <th>Created</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={summary <- @audit.summaries}>
                <td><.badge value={summary.status} /></td>
                <td>{summary.reason}</td>
                <td>{summary.metadata["summary_contract_version"] || "legacy"}</td>
                <td>{summary.metadata["prompt_budget_mode"] || "-"}</td>
                <td>{summary_range(summary)}</td>
                <td>{summary.source_token_estimate} tokens</td>
                <td>{summary.summary_token_estimate} tokens</td>
                <td>{format_datetime(summary.inserted_at)}</td>
              </tr>
              <tr :if={@audit.summaries == []}>
                <td colspan="8" class="text-base-content/60">
                  No compaction history for this chat.
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Stored sanitized transcript</h2>
          <p class="text-xs text-base-content/60">
            Last 5 retained client/model turns only. Sensitive patterns are sanitized before storage;
            raw prompts and raw unsanitized customer text are not available.
          </p>
        </div>
        <div class="space-y-2">
          <div
            :for={message <- @audit.transcript}
            class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
          >
            <div class="mb-1 flex items-center justify-between gap-2 text-xs text-base-content/60">
              <span>{message.sequence} · {message.role}</span>
              <span>{format_datetime(message.inserted_at)}</span>
            </div>
            <p class="whitespace-pre-wrap">{message.content_redacted}</p>
          </div>
          <p :if={@audit.transcript == []} class="text-sm text-base-content/60">
            No retained redacted messages for this chat.
          </p>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Turns</h2>
          <p class="text-xs text-base-content/60">
            Child turns are shopper-visible widget turns. Each one can contain multiple internal
            provider attempts and workflow phases for planner, tool orchestration, and final answer.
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
                <th>User</th>
                <th>Assistant</th>
                <th>Completed</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={turn <- @audit.turns}>
                <td>
                  <.link
                    navigate={~p"/admin/tenants/#{@tenant.id}/chat-turns/#{turn.id}"}
                    class="link link-primary"
                  >
                    {turn.id}
                  </.link>
                </td>
                <td><.badge value={turn.status} /></td>
                <td>{turn.public_status}</td>
                <td>{turn.retry_count}</td>
                <td class="max-w-52 truncate">{turn.user_preview || "-"}</td>
                <td class="max-w-52 truncate">{turn.assistant_preview || "-"}</td>
                <td>{format_datetime(turn.completed_at)}</td>
              </tr>
              <tr :if={@audit.turns == []}>
                <td colspan="7" class="text-base-content/60">No turns for this chat.</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Hub runtime diagnostics</h2>
          <p class="text-xs text-base-content/60">
            Durable worker failures and non-fatal Hub warnings. If this is empty, check Attempts
            for provider-side failures such as receive timeouts.
          </p>
        </div>
        <div class="overflow-x-auto">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Origin</th>
                <th>Turn</th>
                <th>State</th>
                <th>Job</th>
                <th>Attempt</th>
                <th>Error</th>
                <th>At</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={diagnostic <- @audit.runtime_diagnostics}>
                <td>{runtime_origin_label(diagnostic.origin)}</td>
                <td>{diagnostic.turn_id || "-"}</td>
                <td><.badge value={diagnostic.state} /></td>
                <td>{diagnostic.job_id || "-"}</td>
                <td>
                  {runtime_attempt_label(diagnostic)}
                </td>
                <td class="max-w-xl whitespace-pre-wrap">{diagnostic.latest_error || "-"}</td>
                <td>{format_datetime(diagnostic.attempted_at || diagnostic.inserted_at)}</td>
              </tr>
              <tr :if={@audit.runtime_diagnostics == []}>
                <td colspan="7" class="text-base-content/60">
                  No Hub runtime diagnostics for this chat.
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <div class="grid gap-4 lg:grid-cols-2">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Attempts</h2>
          <div class="mt-3 overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>ID</th>
                  <th>Phase</th>
                  <th>Route</th>
                  <th>Status</th>
                  <th>Error</th>
                  <th>Diagnostics</th>
                  <th>Provider ID</th>
                  <th>Gap</th>
                  <th>Retry</th>
                  <th>Tokens</th>
                  <th>Latency</th>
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
                  <td>{attempt.route_id || attempt.provider}</td>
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
                  <td>{(attempt.input_tokens || 0) + (attempt.output_tokens || 0)}</td>
                  <td>{attempt.latency_ms || "-"} ms</td>
                </tr>
                <tr :if={@audit.attempts == []}>
                  <td colspan="11" class="text-base-content/60">No attempts for this chat.</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Retrieval traces</h2>
          <div class="mt-3 space-y-3 text-sm">
            <div :for={trace <- @audit.retrieval_traces}>
              <p class="font-medium">{trace.id}</p>
              <p class="text-base-content/60">
                {trace.retrieval_mode} · {trace.result_count} results · live facts {trace.live_facts_status}
              </p>
              <p class="mt-1 whitespace-pre-wrap">{trace.query_redacted}</p>
            </div>
            <p :if={@audit.retrieval_traces == []} class="text-base-content/60">
              No retrieval traces for this chat.
            </p>
          </div>
        </section>
      </div>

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
                    No provider path events linked to this chat.
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Structured output JSON</h2>
          <p class="text-xs text-base-content/60">
            Sanitized structured outputs retained for seven days and linked to provider attempts.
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
            No structured output JSON was captured for this chat.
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
            No native tool-loop conclusion was captured for this chat.
          </p>
        </div>
      </section>
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, default: nil

  defp memory_field(assigns) do
    ~H"""
    <div class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm">
      <p class="text-xs font-semibold uppercase text-base-content/60">{@label}</p>
      <p class="mt-1 break-words">{@value || "-"}</p>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :items, :list, default: []
  attr :field, :string, required: true

  defp memory_list(assigns) do
    ~H"""
    <div class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm">
      <p class="text-xs font-semibold uppercase text-base-content/60">{@label}</p>
      <div class="mt-2 flex flex-wrap gap-1">
        <span
          :for={item <- @items}
          class="rounded-full bg-base-100 px-2 py-1 text-xs text-base-content/80"
        >
          {Map.get(item, @field)}
        </span>
        <span :if={@items == []} class="text-base-content/60">-</span>
      </div>
    </div>
    """
  end

  defp context_sources(sources) when is_map(sources) do
    order = [
      "system",
      "expertise",
      "summary",
      "memory",
      "recent_transcript",
      "rag_context",
      "planner_state",
      "tool_results",
      "final_answer_contract"
    ]

    order
    |> Enum.map(fn key ->
      %{label: context_source_label(key), tokens: Map.get(sources, key, 0)}
    end)
    |> Enum.reject(&(&1.tokens == 0))
  end

  defp context_sources(_sources), do: []

  defp context_source_label("system"), do: "System"
  defp context_source_label("expertise"), do: "Expertise"
  defp context_source_label("summary"), do: "Compact summary"
  defp context_source_label("memory"), do: "Conversation memory"
  defp context_source_label("recent_transcript"), do: "Active transcript"
  defp context_source_label("rag_context"), do: "RAG context"
  defp context_source_label("planner_state"), do: "Planner state"
  defp context_source_label("tool_results"), do: "Tool results"
  defp context_source_label("final_answer_contract"), do: "Final contract"
  defp context_source_label(key), do: key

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

  defp runtime_response_mode(audit) do
    if Enum.any?(audit.attempts, &live_attempt?/1), do: "Live routes", else: "Demo/fake"
  end

  defp live_attempt?(%{route_id: route_id}) when is_binary(route_id) and route_id != "", do: true
  defp live_attempt?(%{provider: provider}) when provider not in [nil, "fake"], do: true
  defp live_attempt?(_attempt), do: false

  defp runtime_workflow_contract(audit) do
    first_present([
      first_step_metadata(audit.workflow_steps, "workflow_contract"),
      first_attempt_value(audit.attempts, :workflow_contract)
    ])
  end

  defp runtime_context_budget(audit) do
    first_present([
      audit.session.metadata["prompt_budget_mode"],
      audit.context_budget.budget_mode,
      first_attempt_value(audit.attempts, :prompt_budget_mode)
    ])
  end

  defp runtime_daily_cap(audit) do
    first_present([
      audit.session.metadata["daily_attempt_limit"]
    ])
  end

  defp runtime_evaluation_runner(audit) do
    first_present([
      audit.session.metadata["evaluation_runner"]
    ])
  end

  defp first_step_metadata(workflow_steps, key) do
    Enum.find_value(workflow_steps, fn step ->
      case Map.get(step, :metadata) do
        %{} = metadata -> metadata[key]
        _other -> nil
      end
    end)
  end

  defp first_attempt_value(attempts, key) do
    Enum.find_value(attempts, &Map.get(&1, key))
  end

  defp first_present(values) do
    Enum.find_value(values, fn
      value when is_binary(value) and value != "" -> value
      value when is_integer(value) -> value
      _other -> nil
    end) || "-"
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

  defp compaction_decision_label(:not_needed), do: "Not needed"
  defp compaction_decision_label(:schedule), do: "Threshold reached"
  defp compaction_decision_label(:required_before_provider_call), do: "Required before answer"
  defp compaction_decision_label(decision), do: to_string(decision)

  defp summary_range(%{source_start_sequence: start_sequence, source_end_sequence: end_sequence})
       when is_integer(start_sequence) and is_integer(end_sequence) do
    "#{start_sequence}-#{end_sequence}"
  end

  defp summary_range(_summary), do: "-"

  defp structured_summary_sections(%{metadata: %{"structured_summary" => structured}})
       when is_map(structured) do
    [
      {"Intent", structured["stable_customer_intent"]},
      {"Constraints", structured["known_constraints"]},
      {"Products", structured["products_discussed"]},
      {"Negative findings", structured["negative_catalog_findings"]},
      {"Open questions", structured["unresolved_questions"]},
      {"Safe alternatives", structured["safe_alternatives"]},
      {"Decisions", structured["decisions_already_made"]},
      {"Dropped context", structured["stale_or_dropped_context"]},
      {"Next-turn notes", structured["handoff_notes_for_next_turn"]}
    ]
    |> Enum.map(fn {label, value} -> %{label: label, value: value} end)
    |> Enum.reject(fn
      %{value: value} when value in [nil, "", []] -> true
      _section -> false
    end)
  end

  defp structured_summary_sections(_summary), do: []

  defp compression_ratio(%{source_token_estimate: source, summary_token_estimate: summary})
       when is_integer(source) and is_integer(summary) and summary > 0 do
    ratio = Float.round(source / summary, 1)
    "#{ratio}:1"
  end

  defp compression_ratio(_summary), do: "-"
end
