defmodule ChatbotHubVeWeb.Admin.LLMAttemptsLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.Audit.JSONSanitizer
  alias ChatbotHubVe.AdminOperations.LLMAttemptAudit
  alias ChatbotHubVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id, "attempt_id" => attempt_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case LLMAttemptAudit.get(scope, attempt_id) do
      {:ok, audit} ->
        {:ok,
         socket
         |> assign(:page_title, "LLM Attempt Audit")
         |> assign(:tenant, tenant)
         |> assign(:audit, audit)}

      {:error, :not_found} ->
        raise Ecto.NoResultsError, queryable: ChatbotHubVe.LLM.Attempt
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
        title="LLM attempt audit"
        subtitle={"#{@tenant.name} · attempt #{@audit.attempt.id}"}
        back={back_path(@tenant, @audit)}
      />

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-6">
        <.stat label="Status" value={@audit.attempt.status} />
        <.stat label="Phase" value={@audit.attempt.workflow_phase || "-"} />
        <.stat label="Provider path" value={provider_path_label(@audit)} />
        <.stat
          label="Tokens"
          value={(@audit.attempt.input_tokens || 0) + (@audit.attempt.output_tokens || 0)}
        />
        <.stat
          label="Local estimate"
          value={format_money_micros(@audit.attempt.estimated_cost_micros || 0)}
        />
        <.stat
          label="Provider actual"
          value={format_money_micros(@audit.attempt.provider_actual_cost_micros || 0)}
        />
      </div>

      <.diagnosis :if={@audit.diagnosis} diagnosis={@audit.diagnosis} />

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3 flex flex-col gap-2 lg:flex-row lg:items-start lg:justify-between">
          <div>
            <h2 class="font-semibold">Attempt state</h2>
            <p class="text-xs text-base-content/60">
              Tenant-scoped provider attempt, terminal state, retry context, and provider ids.
            </p>
          </div>
          <div class="flex flex-wrap gap-2 text-xs">
            <.badge value={@audit.attempt.status} />
            <.badge value={@audit.attempt.error_type || "no_error"} />
            <.badge value={@audit.attempt.contract_failure || "no_contract_failure"} />
          </div>
        </div>
        <dl class="grid gap-3 text-sm sm:grid-cols-2 lg:grid-cols-4">
          <div>
            <dt class="text-base-content/60">Route</dt>
            <dd class="break-all">{@audit.attempt.route_id || "-"}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Candidate</dt>
            <dd class="break-all">{@audit.attempt.route_candidate_id || "-"}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Requested model</dt>
            <dd class="break-all">{@audit.attempt.requested_model || "-"}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Response model</dt>
            <dd class="break-all">{@audit.attempt.model}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">HTTP status</dt>
            <dd>{io_value(@audit.io_audit, :provider_http_status) || "-"}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Finish reason</dt>
            <dd>
              {@audit.attempt.finish_reason || io_value(@audit.io_audit, :finish_reason) || "-"}
            </dd>
          </div>
          <div>
            <dt class="text-base-content/60">Provider id</dt>
            <dd class="break-all">{provider_id(@audit)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Latency</dt>
            <dd>{@audit.attempt.latency_ms || "-"} ms</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Usage source</dt>
            <dd>{usage_source_label(@audit.attempt.usage_source)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Local estimate</dt>
            <dd>{format_money_micros(@audit.attempt.estimated_cost_micros || 0)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Provider actual</dt>
            <dd>{format_money_micros(@audit.attempt.provider_actual_cost_micros || 0)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Provider unit</dt>
            <dd>{@audit.attempt.provider_actual_cost_unit || "-"}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Provider usage cost</dt>
            <dd>{@audit.attempt.provider_usage_cost || "-"}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Provider total tokens</dt>
            <dd>{@audit.attempt.provider_usage_total_tokens || "-"}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Reasoning tokens</dt>
            <dd>{@audit.attempt.reasoning_tokens || "-"}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Cache tokens</dt>
            <dd>{token_pair(@audit.attempt.cached_tokens, @audit.attempt.cache_write_tokens)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Audio tokens</dt>
            <dd>
              {token_pair(@audit.attempt.prompt_audio_tokens, @audit.attempt.completion_audio_tokens)}
            </dd>
          </div>
          <div>
            <dt class="text-base-content/60">Media tokens</dt>
            <dd>
              {token_pair(@audit.attempt.prompt_media_tokens, @audit.attempt.completion_media_tokens)}
            </dd>
          </div>
          <div>
            <dt class="text-base-content/60">Generation reconciliation</dt>
            <dd>{generation_reconciliation_label(@audit.attempt)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Generation provider</dt>
            <dd>{@audit.attempt.generation_provider_name || "-"}</dd>
          </div>
        </dl>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Workflow state</h2>
          <p class="text-xs text-base-content/60">
            Compact server-owned phase state linked to this attempt.
          </p>
        </div>
        <.workflow_state_timeline
          snapshots={@audit.workflow_state_snapshots}
          tenant_id={@tenant.id}
          empty_label="No workflow-state snapshots are linked to this attempt."
        />
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Provider request JSON</h2>
          <p class="text-xs text-base-content/60">
            Exact backend request body after audit sanitization, captured before the provider call.
          </p>
        </div>
        <div :if={@audit.io_audit} class="mb-3 grid gap-2 text-xs md:grid-cols-4">
          <p>bytes: {io_value(@audit.io_audit, :request_bytes) || "-"}</p>
          <p>sha: {short_sha(io_value(@audit.io_audit, :request_sha256))}</p>
          <p>response bytes: {io_value(@audit.io_audit, :response_bytes) || "-"}</p>
          <p>response sha: {short_sha(io_value(@audit.io_audit, :response_sha256))}</p>
        </div>
        <pre class="max-h-[34rem] overflow-auto whitespace-pre-wrap break-words rounded-md bg-base-200/60 p-3 text-xs leading-relaxed">{pretty_json(io_payload(@audit.io_audit, :request_json_redacted))}</pre>
        <p :if={!@audit.io_audit} class="mt-3 text-sm text-base-content/60">
          No attempt I/O audit row exists for this attempt. Older attempts may predate Phase 41.
        </p>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Provider output JSON</h2>
          <p class="text-xs text-base-content/60">
            Sanitized provider success body, HTTP error body, or transport error summary.
          </p>
        </div>
        <div class="grid gap-4 lg:grid-cols-2">
          <div>
            <h3 class="mb-2 text-sm font-semibold">Response</h3>
            <pre class="max-h-[32rem] overflow-auto whitespace-pre-wrap break-words rounded-md bg-base-200/60 p-3 text-xs leading-relaxed">{pretty_json(io_payload(@audit.io_audit, :response_json_redacted))}</pre>
          </div>
          <div>
            <h3 class="mb-2 text-sm font-semibold">Error</h3>
            <pre class="max-h-[32rem] overflow-auto whitespace-pre-wrap break-words rounded-md bg-base-200/60 p-3 text-xs leading-relaxed">{pretty_json(io_payload(@audit.io_audit, :error_json_redacted))}</pre>
          </div>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Prompt manifest and structured audits</h2>
          <p class="text-xs text-base-content/60">
            Application-built prompt layers and strict structured-output audit artifacts.
          </p>
        </div>
        <div class="grid gap-4 xl:grid-cols-2">
          <div class="space-y-3">
            <.prompt_manifest_panel
              :for={manifest <- @audit.context_manifests}
              manifest={manifest}
              id_prefix={"llm-attempt-#{@audit.attempt.id}-manifest"}
            />
            <p :if={@audit.context_manifests == []} class="text-sm text-base-content/60">
              No safe prompt manifest recorded for this attempt.
            </p>
          </div>
          <div class="space-y-3">
            <details
              :for={audit <- @audit.structured_output_audits}
              class="rounded-md bg-base-200/40 p-3"
              open
            >
              <summary class="cursor-pointer text-sm font-semibold">
                {audit.workflow_phase} · {audit.parse_status} · {audit.schema_name || "-"}
              </summary>
              <pre class="mt-3 max-h-96 overflow-auto whitespace-pre-wrap break-words text-xs">{pretty_json(audit.output_redacted)}</pre>
            </details>
            <p :if={@audit.structured_output_audits == []} class="text-sm text-base-content/60">
              No structured-output audit recorded for this attempt.
            </p>
          </div>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Provider path statistics</h2>
          <p class="text-xs text-base-content/60">
            Seven-day provider-path outcomes for this provider/model, including failed retry cost.
          </p>
        </div>
        <div class="overflow-x-auto">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Path</th>
                <th>Status</th>
                <th>Failure</th>
                <th>Count</th>
                <th>Retries</th>
                <th>Avg latency</th>
                <th>Cost</th>
                <th>Failed cost</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @audit.provider_path_statistics}>
                <td>{provider_path_label(row)}</td>
                <td><.badge value={row.path_status} /></td>
                <td>{row.failure_category || "-"}</td>
                <td>{row.count}</td>
                <td>{row.retry_count || 0}</td>
                <td>{format_average_latency(row.average_latency_ms)}</td>
                <td>{format_money_micros(row.estimated_cost_micros || 0)}</td>
                <td>{format_money_micros(row.failed_estimated_cost_micros || 0)}</td>
              </tr>
              <tr :if={@audit.provider_path_statistics == []}>
                <td colspan="8" class="text-base-content/60">No recent provider statistics.</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-3">
          <h2 class="font-semibold">Linked artifacts</h2>
          <p class="text-xs text-base-content/60">
            Tool-loop state, provider path events, workflow steps, retrieval traces, and messages.
          </p>
        </div>
        <div class="grid gap-4 xl:grid-cols-2">
          <.artifact_table title="Sibling attempts" rows={@audit.sibling_attempts} />
          <.artifact_table title="Provider path events" rows={@audit.provider_path_events} />
          <.artifact_table title="Native tool loop" rows={@audit.tool_loop_audits} />
          <.artifact_table title="Workflow steps" rows={@audit.workflow_steps} />
          <.artifact_table title="Retrieval traces" rows={@audit.retrieval_traces} />
          <div>
            <h3 class="mb-2 text-sm font-semibold">Messages</h3>
            <div class="space-y-2 text-sm">
              <p :if={@audit.user_message} class="rounded-md bg-base-200/40 p-3">
                <span class="font-semibold">User #{@audit.user_message.sequence}:</span>
                {@audit.user_message.content_redacted}
              </p>
              <p :if={@audit.assistant_message} class="rounded-md bg-base-200/40 p-3">
                <span class="font-semibold">Assistant #{@audit.assistant_message.sequence}:</span>
                {@audit.assistant_message.content_redacted}
              </p>
              <p :if={!@audit.user_message && !@audit.assistant_message} class="text-base-content/60">
                No linked messages.
              </p>
            </div>
          </div>
        </div>
      </section>
    </Layouts.app>
    """
  end

  attr :title, :string, required: true
  attr :rows, :list, required: true

  def artifact_table(assigns) do
    ~H"""
    <div>
      <h3 class="mb-2 text-sm font-semibold">{@title}</h3>
      <div class="space-y-2">
        <details :for={row <- @rows} class="rounded-md bg-base-200/40 p-3">
          <summary class="cursor-pointer text-xs font-semibold">{artifact_summary(row)}</summary>
          <pre class="mt-3 max-h-80 overflow-auto whitespace-pre-wrap break-words text-xs">{pretty_json(row)}</pre>
        </details>
        <p :if={@rows == []} class="text-sm text-base-content/60">No rows.</p>
      </div>
    </div>
    """
  end

  defp back_path(tenant, %{session: %{id: session_id}}) when is_binary(session_id),
    do: ~p"/admin/tenants/#{tenant.id}/conversations/#{session_id}"

  defp back_path(tenant, _audit), do: ~p"/admin/tenants/#{tenant.id}/llm-operations"

  defp io_payload(nil, _field), do: %{}
  defp io_payload(%{} = audit, field), do: Map.get(audit, field, %{}) || %{}

  defp io_value(nil, _field), do: nil
  defp io_value(%{} = audit, field), do: Map.get(audit, field)

  defp pretty_json(value) do
    (value || %{})
    |> JSONSanitizer.sanitize()
    |> Jason.encode!(pretty: true)
  end

  defp provider_path_label(%{io_audit: %{} = io}) do
    provider_path_label(%{
      provider: io.provider,
      requested_model: io.model,
      openrouter_provider_name: io.openrouter_provider_name,
      openrouter_model_permaslug: io.openrouter_model_permaslug,
      openrouter_endpoint_id: io.openrouter_endpoint_id
    })
  end

  defp provider_path_label(%{attempt: attempt}) do
    provider_path_label(%{
      provider: attempt.provider,
      requested_model: attempt.requested_model || attempt.model
    })
  end

  defp provider_path_label(row) when is_map(row) do
    [
      row[:openrouter_provider_name] || row["openrouter_provider_name"] || row[:provider],
      row[:openrouter_model_permaslug] || row["openrouter_model_permaslug"] ||
        row[:requested_model],
      row[:openrouter_endpoint_id] || row["openrouter_endpoint_id"]
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "-"
      values -> Enum.join(values, " / ")
    end
  end

  defp provider_id(%{io_audit: %{} = io}) do
    io.provider_generation_id || io.provider_body_id || io.openrouter_endpoint_id || "-"
  end

  defp provider_id(%{attempt: %{provider_correlation: correlation}}) when is_map(correlation) do
    correlation["generation_id"] || correlation["body_id"] || "-"
  end

  defp provider_id(_audit), do: "-"

  defp short_sha(sha) when is_binary(sha) and sha != "", do: String.slice(sha, 0, 12)
  defp short_sha(_sha), do: "-"

  defp format_average_latency(nil), do: "-"
  defp format_average_latency(value), do: "#{value} ms"

  defp usage_source_label("openrouter_response"), do: "OpenRouter response usage"
  defp usage_source_label("openrouter_generation"), do: "OpenRouter generation reconciliation"
  defp usage_source_label("missing_provider_usage"), do: "Missing provider usage"
  defp usage_source_label("local_estimate"), do: "Local estimate"
  defp usage_source_label("provider_actual"), do: "Provider actual"
  defp usage_source_label(source) when is_binary(source) and source != "", do: source
  defp usage_source_label(_source), do: "-"

  defp token_pair(nil, nil), do: "-"
  defp token_pair(left, nil), do: to_string(left)
  defp token_pair(nil, right), do: to_string(right)
  defp token_pair(left, right), do: "#{left} / #{right}"

  defp generation_reconciliation_label(%{generation_reconciliation_status: nil}), do: "-"

  defp generation_reconciliation_label(attempt) do
    [
      attempt.generation_reconciliation_status,
      attempt.generation_finish_reason,
      generation_latency(attempt.generation_latency_ms),
      attempt.generation_reconciled_at
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "-"
      parts -> Enum.join(parts, " · ")
    end
  end

  defp generation_latency(nil), do: nil
  defp generation_latency(value), do: "#{value} ms"

  defp artifact_summary(%{id: id, status: status}) when not is_nil(status),
    do: "#{id} · #{status}"

  defp artifact_summary(%{id: id, stage: stage}) when not is_nil(stage), do: "#{id} · #{stage}"
  defp artifact_summary(%{id: id}), do: to_string(id)
  defp artifact_summary(%{llm_attempt_id: id, workflow_phase: phase}), do: "#{id} · #{phase}"
  defp artifact_summary(row), do: row |> inspect() |> String.slice(0, 80)
end
