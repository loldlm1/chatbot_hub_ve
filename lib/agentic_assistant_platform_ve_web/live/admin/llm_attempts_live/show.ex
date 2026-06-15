defmodule AgenticAssistantPlatformVeWeb.Admin.LLMAttemptsLive.Show do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents
  import AgenticAssistantPlatformVeWeb.AdminEvidenceComponents

  alias AgenticAssistantPlatformVe.AdminOperations.AttemptComparison
  alias AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAudit
  alias AgenticAssistantPlatformVe.AdminOperations.ReturnPath
  alias AgenticAssistantPlatformVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id, "attempt_id" => attempt_id} = params, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case LLMAttemptAudit.get(scope, attempt_id) do
      {:ok, audit} ->
        return_to = ReturnPath.attempt(tenant.id, audit, params["return_to"])

        {:ok,
         socket
         |> assign(:page_title, "LLM Attempt Inspector")
         |> assign(:tenant, tenant)
         |> assign(:audit, audit)
         |> assign(:return_to, return_to)
         |> assign(:comparison, AttemptComparison.from_attempt(audit, params["compare"]))}

      {:error, :not_found} ->
        raise Ecto.NoResultsError, queryable: AgenticAssistantPlatformVe.LLM.Attempt
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign(
       :return_to,
       ReturnPath.attempt(socket.assigns.tenant.id, socket.assigns.audit, params["return_to"])
     )
     |> assign(
       :comparison,
       AttemptComparison.from_attempt(socket.assigns.audit, params["compare"])
     )}
  end

  @impl true
  def handle_event("toggle_compare", %{"attempt_id" => attempt_id}, socket) do
    case AttemptComparison.toggle(socket.assigns.comparison, attempt_id) do
      {:ok, ids} ->
        {:noreply,
         push_patch(socket,
           to:
             attempt_path(
               socket.assigns.tenant.id,
               socket.assigns.audit.attempt.id,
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
        title="LLM attempt inspector"
        subtitle={"#{@tenant.name} · attempt #{@audit.attempt.id}"}
        back={@return_to}
      >
        <:actions>
          <a
            href={~p"/admin/tenants/#{@tenant.id}/exports/attempts/#{@audit.attempt.id}"}
            download
            class="btn btn-outline btn-sm"
          >
            <.icon name="hero-arrow-down-tray" class="size-4" /> Export safe JSON
          </a>
        </:actions>
      </.admin_header>

      <section
        class="rounded-lg border border-base-300 bg-base-100 p-4"
        aria-labelledby="attempt-summary-title"
        data-attempt-inspector={@audit.attempt.id}
      >
        <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Summary
            </p>
            <h2 id="attempt-summary-title" class="mt-1 font-semibold">
              Outcome, route, retry, and timing
            </h2>
            <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
              Start here for what happened. Safe structural I/O, workflow state, and raw-safe
              metadata appear later and never include provider bodies or prompt text.
            </p>
          </div>
          <div class="flex flex-wrap gap-2">
            <.status value={@audit.summary.outcome} />
            <.status value={@audit.summary.mode} />
          </div>
        </div>

        <div class="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
          <.metric label="Status" value={@audit.attempt.status} />
          <.metric label="Phase" value={display(@audit.summary.phase)} />
          <.metric label="Route position" value={display(@audit.summary.route.label)} />
          <.metric label="Retry scope" value={retry_scope_label(@audit.summary.retry)} />
          <.metric
            label="Wall time"
            value={duration_ms(@audit.summary.timings.wall_elapsed_ms)}
            detail={"Provider #{duration_ms(@audit.summary.timings.provider_elapsed_ms)}"}
          />
        </div>

        <dl class="mt-4 grid gap-3 text-sm md:grid-cols-2 xl:grid-cols-4">
          <.kv label="Route" value={@audit.summary.route.route_id} />
          <.kv label="Candidate" value={candidate_label(@audit.summary.route)} />
          <.kv label="Provider" value={@audit.summary.provider.provider} />
          <.kv label="Requested model" value={@audit.summary.provider.requested_model} />
          <.kv label="Response model" value={@audit.summary.provider.response_model} />
          <.kv label="HTTP status" value={@audit.summary.provider.http_status} />
          <.kv label="Finish reason" value={@audit.summary.provider.finish_reason} />
          <.kv label="Provider id" value={@audit.summary.provider.provider_id} />
        </dl>
      </section>

      <.admin_budget_meters
        context={
          %{
            state: :unknown,
            source: :attempt_prompt_manifest,
            source_label: "Prompt manifest panel",
            manifest_count: length(@audit.context_manifests),
            budget_mode: @audit.attempt.metadata["prompt_budget_mode"] || "unknown",
            retained_context_tokens: nil,
            input_token_estimate: nil,
            before_window_tokens: nil,
            omitted_token_estimate: nil,
            compaction_threshold_tokens: nil,
            hard_cap_tokens: nil,
            pressure_percent: nil,
            hard_cap_percent: nil,
            unavailable_reason:
              "Attempt-level context pressure is shown in each prompt manifest below."
          }
        }
        spend={@audit.provider_spend}
      />

      <.diagnosis :if={@audit.diagnosis} diagnosis={@audit.diagnosis} />

      <.attempt_comparison comparison={@comparison} />

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-4">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Diagnostics
          </p>
          <h2 class="mt-1 font-semibold">Mode, healing, usage, and contract</h2>
          <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
            Retry, fallback, strict-schema, tool-call, and healing signals are explicit. Missing
            legacy fields are shown as unavailable rather than inferred.
          </p>
        </div>

        <div class="grid gap-4 lg:grid-cols-2">
          <.diagnostic_card title="Retry and fallback" rows={retry_rows(@audit.diagnostics.retry)} />
          <.diagnostic_card title="Healing" rows={healing_rows(@audit.summary.healing)} />
          <.diagnostic_card title="Usage and cost" rows={usage_rows(@audit.summary.usage)} />
          <.diagnostic_card title="Contract and tools" rows={contract_rows(@audit.diagnostics)} />
        </div>

        <div :if={@audit.diagnostics.unavailable_fields != []} class="mt-4">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Unavailable legacy fields
          </p>
          <ul class="mt-2 flex flex-wrap gap-2">
            <li
              :for={field <- @audit.diagnostics.unavailable_fields}
              class="rounded-full border border-base-300 bg-base-200/40 px-2 py-1 text-xs"
            >
              {field}
            </li>
          </ul>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Provider path
            </p>
            <h2 class="mt-1 font-semibold">Route timeline and recent path statistics</h2>
            <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
              Provider-path rows are operational metadata only: route, model, endpoint, status,
              timing, retry flags, and cost counters.
            </p>
          </div>
          <.evidence_level level="diagnostics" />
        </div>

        <ol class="mt-4 space-y-3">
          <li
            :for={event <- @audit.provider_path.events}
            class="rounded-md border border-base-300 bg-base-200/25 p-3"
          >
            <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
              <div class="min-w-0">
                <div class="flex flex-wrap items-center gap-2">
                  <span class="rounded-full bg-base-300 px-2 py-0.5 text-xs font-semibold">
                    #{display(event.index)}
                  </span>
                  <h3 class="font-semibold">{provider_path_label(event)}</h3>
                  <.status value={event.status || "unknown"} compact />
                </div>
                <p class="mt-2 text-sm text-base-content/70">
                  Route {display(event.route_id)} · {duration_ms(event.latency_ms)} · {format_money_micros(
                    event.estimated_cost_micros || 0
                  )}
                </p>
              </div>
              <.safe_code_viewer
                id={"attempt-#{@audit.attempt.id}-provider-path-#{event.index || "event"}"}
                label="Request flags"
                content={event.request_flags || %{}}
                format={:json}
                copyable={false}
              />
            </div>
          </li>
        </ol>
        <p :if={@audit.provider_path.events == []} class="mt-3 text-sm text-base-content/60">
          No provider-path event row was recorded for this attempt.
        </p>

        <div class="mt-4 overflow-x-auto">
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
              <tr :for={row <- @audit.provider_path.statistics}>
                <td>{provider_path_label(row)}</td>
                <td><.status value={row.path_status || "unknown"} compact /></td>
                <td>{display(row.failure_category)}</td>
                <td>{row.count}</td>
                <td>{row.retry_count || 0}</td>
                <td>{duration_ms(row.average_latency_ms)}</td>
                <td>{format_money_micros(row.estimated_cost_micros || 0)}</td>
                <td>{format_money_micros(row.failed_estimated_cost_micros || 0)}</td>
              </tr>
              <tr :if={@audit.provider_path.statistics == []}>
                <td colspan="8" class="text-base-content/60">No recent provider statistics.</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-4">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Safe structural I/O
          </p>
          <h2 class="mt-1 font-semibold">Safe request and response structures</h2>
          <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
            {@audit.safe_structural_io.copy}
          </p>
        </div>

        <div class="grid gap-4 xl:grid-cols-2">
          <.structure_panel section={@audit.safe_structural_io.request} />
          <.structure_panel section={@audit.safe_structural_io.response} />
          <.structure_panel section={@audit.safe_structural_io.error} />
          <div class="rounded-md border border-base-300 bg-base-200/25 p-3 text-sm">
            <h3 class="font-semibold">Structural retention</h3>
            <dl class="mt-3 grid gap-2">
              <.kv label="Retention policy" value={@audit.safe_structural_io.retention_policy} />
              <.kv label="Raw provider body" value="Unavailable" />
              <.kv label="Provider body export" value="Unavailable" />
            </dl>
          </div>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-4">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Prompt and workflow references
          </p>
          <h2 class="mt-1 font-semibold">Prompt references and structured evidence</h2>
          <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
            Prompt manifests expose safe layer structure, hashes, token estimates, and metadata
            references. They do not reconstruct prompt content.
          </p>
        </div>

        <div class="space-y-4">
          <.workflow_state_timeline
            snapshots={@audit.prompt_references.workflow_state_snapshots}
            tenant_id={@tenant.id}
            empty_label="No workflow-state snapshots are linked to this attempt."
          />

          <.prompt_manifest_panel
            :for={manifest <- @audit.prompt_references.manifests}
            manifest={manifest}
            id_prefix={"llm-attempt-#{@audit.attempt.id}-manifest"}
          />
          <p :if={@audit.prompt_references.manifests == []} class="text-sm text-base-content/60">
            No safe prompt manifest recorded for this attempt.
          </p>

          <div class="grid gap-4 xl:grid-cols-2">
            <.artifact_panel
              title="Structured output audits"
              rows={@audit.prompt_references.structured_outputs}
            />
            <.artifact_panel
              title="Native tool loop"
              rows={@audit.prompt_references.tool_loop_audits}
            />
            <.artifact_panel title="Workflow steps" rows={@audit.prompt_references.workflow_steps} />
            <.artifact_panel
              title="Retrieval traces"
              rows={@audit.prompt_references.retrieval_traces}
            />
          </div>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="mb-4">
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Linked tenant resources
          </p>
          <h2 class="mt-1 font-semibold">Session, turn, messages, and sibling attempts</h2>
        </div>

        <div class="grid gap-4 xl:grid-cols-2">
          <div class="rounded-md border border-base-300 bg-base-200/25 p-3">
            <h3 class="font-semibold">Tenant-scoped links</h3>
            <div class="mt-3 flex flex-wrap gap-2">
              <.link
                :if={@audit.session}
                navigate={~p"/admin/tenants/#{@tenant.id}/conversations/#{@audit.session.id}"}
                class="btn btn-outline btn-sm"
              >
                Open session
              </.link>
              <.link
                :if={@audit.turn}
                navigate={~p"/admin/tenants/#{@tenant.id}/turns/#{@audit.turn.id}"}
                class="btn btn-outline btn-sm"
              >
                Open turn
              </.link>
            </div>
          </div>
          <.artifact_panel title="Sibling attempts" rows={@audit.sibling_attempts} />
          <div class="xl:col-span-2">
            <h3 class="mb-2 text-sm font-semibold">Redacted linked messages</h3>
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

      <.safe_code_viewer
        id="attempt-raw-safe-metadata"
        label="Raw safe metadata"
        content={@audit.raw_safe_metadata}
        format={:json}
      />
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp kv(assigns) do
    ~H"""
    <div>
      <dt class="text-base-content/60">{@label}</dt>
      <dd class="break-words font-medium">{display(@value)}</dd>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :rows, :list, required: true

  defp diagnostic_card(assigns) do
    ~H"""
    <section class="rounded-md border border-base-300 bg-base-200/25 p-3">
      <h3 class="font-semibold">{@title}</h3>
      <dl class="mt-3 grid grid-cols-2 gap-2 text-sm">
        <%= for {label, value} <- @rows do %>
          <.kv label={label} value={value} />
        <% end %>
      </dl>
    </section>
    """
  end

  attr :section, :map, required: true

  defp structure_panel(assigns) do
    ~H"""
    <section class="rounded-md border border-base-300 bg-base-200/25 p-3">
      <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <h3 class="font-semibold">{@section.label}</h3>
          <p class="mt-1 text-xs text-base-content/60">
            sha={@section.sha256_short} · bytes={display(@section.bytes)}
          </p>
        </div>
        <.status value={@section.state} compact />
      </div>

      <pre
        :if={@section.available?}
        class="mt-3 max-h-[32rem] overflow-auto whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs leading-relaxed"
      >{safe_json(@section.payload)}</pre>
      <p :if={!@section.available?} class="mt-3 text-sm text-base-content/60">
        {@section.unavailable_reason}
      </p>
    </section>
    """
  end

  attr :title, :string, required: true
  attr :rows, :list, required: true

  defp artifact_panel(assigns) do
    ~H"""
    <div>
      <h3 class="mb-2 text-sm font-semibold">{@title}</h3>
      <div class="space-y-2">
        <details :for={row <- @rows} class="rounded-md bg-base-200/40 p-3">
          <summary class="cursor-pointer text-xs font-semibold">{artifact_summary(row)}</summary>
          <pre class="mt-3 max-h-80 overflow-auto whitespace-pre-wrap break-words text-xs">{safe_json(row)}</pre>
        </details>
        <p :if={@rows == []} class="text-sm text-base-content/60">No rows.</p>
      </div>
    </div>
    """
  end

  defp attempt_path(tenant_id, attempt_id, return_to, comparison_ids) do
    query =
      %{"return_to" => return_to}
      |> maybe_put("compare", AttemptComparison.encode(comparison_ids))

    ~p"/admin/tenants/#{tenant_id}/attempts/#{attempt_id}?#{query}"
  end

  defp maybe_put(params, _key, nil), do: params
  defp maybe_put(params, key, value), do: Map.put(params, key, value)

  defp retry_rows(retry) do
    [
      {"Route retry", retry_pair(retry.route_retry_index, retry.route_retry_budget)},
      {"Response retry", retry_pair(retry.response_retry_remaining, retry.response_retry_budget)},
      {"Decision", retry.decision},
      {"Exhausted", retry.exhausted},
      {"Fallback reason", retry.fallback_reason},
      {"Terminal reason", retry.terminal_reason}
    ]
  end

  defp healing_rows(healing) do
    [
      {"Recovery", healing.recovery_state},
      {"Recovered by later attempt", healing.recovered?},
      {"Sibling attempts", healing.sibling_attempt_count},
      {"Succeeded after", healing.succeeded_after?}
    ]
  end

  defp usage_rows(usage) do
    [
      {"Usage source", usage_source_label(usage.usage_source)},
      {"Tokens", "#{usage.total_tokens} total"},
      {"Provider tokens", usage.provider_total_tokens},
      {"Local estimate", format_money_micros(usage.estimated_cost_micros)},
      {"Provider actual", format_money_micros(usage.provider_actual_cost_micros)},
      {"Provider usage cost", usage.provider_usage_cost},
      {"Provider unit", usage.provider_actual_cost_unit},
      {"Reasoning tokens", usage.reasoning_tokens},
      {"Cache tokens", token_pair(usage.cached_tokens, usage.cache_write_tokens)}
    ]
  end

  defp contract_rows(diagnostics) do
    contract = diagnostics.contract
    tool = diagnostics.tool_call

    [
      {"Structured requested", contract.structured_output_requested},
      {"Strict schema", contract.structured_output_strict},
      {"Schema", schema_label(contract)},
      {"Response format sent", contract.response_format_sent},
      {"Contract failure", contract.contract_failure},
      {"Tools sent", tool.tools_sent},
      {"Native tool status", tool.native_tool_status},
      {"Tool audit rows", tool.audit_count}
    ]
  end

  defp retry_pair("unavailable", "unavailable"), do: "Unavailable"
  defp retry_pair(index, "unavailable"), do: display(index)
  defp retry_pair("unavailable", budget), do: "Unavailable of #{budget}"
  defp retry_pair(index, budget), do: "#{index} of #{budget}"

  defp retry_scope_label(%{clear?: false}), do: "Unavailable"
  defp retry_scope_label(retry), do: retry_pair(retry.route_retry_index, retry.route_retry_budget)

  defp candidate_label(route) do
    [
      route.candidate_role,
      route.candidate_index,
      route.provider_strategy,
      route.candidate_id
    ]
    |> Enum.reject(&(&1 in [nil, "", "unavailable"]))
    |> case do
      [] -> "Unavailable"
      values -> Enum.join(values, " / ")
    end
  end

  defp provider_path_label(row) when is_map(row) do
    [
      row[:provider] || row["openrouter_provider_name"] || row["provider"],
      row[:response_model] || row["openrouter_model_permaslug"] || row[:requested_model] ||
        row["requested_model"],
      row[:endpoint_id] || row["openrouter_endpoint_id"]
    ]
    |> Enum.reject(&(&1 in [nil, "", "unavailable"]))
    |> case do
      [] -> "Unavailable"
      values -> Enum.join(values, " / ")
    end
  end

  defp schema_label(contract) do
    cond do
      contract.schema_name != "unavailable" and contract.schema_sha256 != "unavailable" ->
        "#{contract.schema_name}@#{contract.schema_sha256}"

      contract.schema_name != "unavailable" ->
        contract.schema_name

      contract.schema_sha256 != "unavailable" ->
        contract.schema_sha256

      true ->
        "Unavailable"
    end
  end

  defp duration_ms(value) when value in [nil, "", "unavailable"], do: "Unavailable"
  defp duration_ms(value), do: "#{value} ms"

  defp display(nil), do: "Unavailable"
  defp display(""), do: "Unavailable"
  defp display("unavailable"), do: "Unavailable"
  defp display(value) when is_boolean(value), do: if(value, do: "Yes", else: "No")
  defp display(value) when is_atom(value), do: value |> to_string() |> String.replace("_", " ")
  defp display(value), do: to_string(value)

  defp usage_source_label("openrouter_response"), do: "OpenRouter response usage"
  defp usage_source_label("openrouter_generation"), do: "OpenRouter generation reconciliation"
  defp usage_source_label("missing_provider_usage"), do: "Missing provider usage"
  defp usage_source_label("local_estimate"), do: "Local estimate"
  defp usage_source_label("provider_actual"), do: "Provider actual"
  defp usage_source_label(source), do: display(source)

  defp token_pair("unavailable", "unavailable"), do: "Unavailable"
  defp token_pair(left, "unavailable"), do: display(left)
  defp token_pair("unavailable", right), do: display(right)
  defp token_pair(left, right), do: "#{left} / #{right}"

  defp artifact_summary(%{id: id, status: status}) when not is_nil(status),
    do: "#{id} · #{status}"

  defp artifact_summary(%{id: id, stage: stage}) when not is_nil(stage), do: "#{id} · #{stage}"
  defp artifact_summary(%{id: id}), do: to_string(id)
  defp artifact_summary(%{llm_attempt_id: id, workflow_phase: phase}), do: "#{id} · #{phase}"
  defp artifact_summary(row), do: row |> inspect() |> String.slice(0, 80)
end
