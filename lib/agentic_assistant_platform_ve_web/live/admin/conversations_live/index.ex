defmodule AgenticAssistantPlatformVeWeb.Admin.ConversationsLive.Index do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.Filters
  alias AgenticAssistantPlatformVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    {:ok,
     socket
     |> assign(:page_title, "Conversations")
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:filter_errors, %{})
     |> assign(:filters, %Filters{})
     |> assign(:filter_form, filter_form(%Filters{}))
     |> assign(:explorer, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {filters, errors} =
      case Filters.parse(params) do
        {:ok, filters} -> {filters, %{}}
        {:error, filters, errors} -> {filters, errors}
      end

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:filter_errors, errors)
     |> assign(:filter_form, filter_form(filters))
     |> assign(:explorer, AdminOperations.conversation_explorer(socket.assigns.scope, filters))}
  end

  @impl true
  def handle_event("filter", %{"filters" => params}, socket) do
    filters =
      case Filters.parse(params) do
        {:ok, filters} -> filters
        {:error, filters, _errors} -> filters
      end

    {:noreply, push_patch(socket, to: conversations_path(socket.assigns.tenant.id, filters))}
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
      <.page_header
        title="Conversations"
        subtitle={"#{@tenant.name} · bounded session discovery without raw message content"}
        back={~p"/admin/tenants/#{@tenant.id}"}
      >
        <:metadata :if={@explorer}>
          <span class="text-base-content/60">
            Page {@explorer.page.number} · up to {@explorer.page.size} records
          </span>
          <span class="text-base-content/60">UTC activity dates</span>
        </:metadata>
      </.page_header>

      <.form for={@filter_form} phx-submit="filter">
        <.filter_bar
          id="conversation-filters"
          title="Conversation filters"
          summary={filter_summary(@explorer)}
        >
          <:actions>
            <button type="submit" class="btn btn-primary btn-sm">Apply filters</button>
            <.link
              navigate={~p"/admin/tenants/#{@tenant.id}/conversations"}
              class="btn btn-ghost btn-sm"
            >
              Reset
            </.link>
          </:actions>
          <.input
            field={@filter_form[:id]}
            label="Session public ID"
            placeholder="chat_sess_..."
          />
          <.input
            field={@filter_form[:status]}
            type="select"
            label="Session status"
            options={status_options()}
          />
          <.input
            field={@filter_form[:outcome]}
            type="select"
            label="Outcome"
            options={outcome_options()}
          />
          <.input field={@filter_form[:from]} type="date" label="Active from" />
          <.input field={@filter_form[:to]} type="date" label="Active to" />
          <.input field={@filter_form[:model]} label="Model" placeholder="openai/gpt-oss-120b" />
          <.input field={@filter_form[:route]} label="Route" placeholder="openrouter:preferred" />
          <.input
            field={@filter_form[:phase]}
            type="select"
            label="Workflow phase"
            options={phase_options()}
          />
          <.input
            field={@filter_form[:min_tokens]}
            type="number"
            label="Minimum tokens"
            min="0"
            step="1"
          />
          <.input
            field={@filter_form[:max_tokens]}
            type="number"
            label="Maximum tokens"
            min="0"
            step="1"
          />
          <.input
            field={@filter_form[:min_cost_micros]}
            type="number"
            label="Minimum cost (micros)"
            min="0"
            step="1"
          />
          <.input
            field={@filter_form[:max_cost_micros]}
            type="number"
            label="Maximum cost (micros)"
            min="0"
            step="1"
          />
          <.input
            field={@filter_form[:sort]}
            type="select"
            label="Sort"
            options={sort_options()}
          />
          <.input
            field={@filter_form[:page_size]}
            type="select"
            label="Rows per page"
            options={[{"10", 10}, {"25", 25}, {"50", 50}, {"100", 100}]}
          />
        </.filter_bar>
      </.form>

      <.state_panel
        :if={map_size(@filter_errors) > 0}
        kind={:warning}
        title="Some filters were normalized"
        message={filter_error_message(@filter_errors)}
      />

      <.state_panel
        :if={@explorer && @explorer.data_state == :empty}
        kind={:empty}
        title="No conversations yet"
        message="This tenant has no stored chat sessions. New widget activity will appear here as bounded aggregate records."
      />

      <.state_panel
        :if={@explorer && @explorer.data_state == :filtered_empty}
        kind={:empty}
        title="No conversations match these filters"
        message="Remove one or more filters, broaden the date or usage range, or reset the investigation."
      >
        <:actions>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/conversations"}
            class="btn btn-primary btn-sm"
          >
            Reset filters
          </.link>
        </:actions>
      </.state_panel>

      <.state_panel
        :if={@explorer && @explorer.data_state == :page_empty}
        kind={:empty}
        title="This result page is empty"
        message="Return to the previous result page or reset pagination."
      >
        <:actions>
          <.link navigate={previous_path(@tenant.id, @filters)} class="btn btn-primary btn-sm">
            Previous page
          </.link>
        </:actions>
      </.state_panel>

      <section
        :if={@explorer && @explorer.rows != []}
        class="min-w-0 max-w-full"
        aria-labelledby="conversation-results-title"
        data-conversation-explorer
      >
        <div class="flex flex-col gap-2 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Bounded aggregate records
            </p>
            <h2 id="conversation-results-title" class="mt-1 text-lg font-semibold">
              Conversation results
            </h2>
          </div>
          <p class="text-xs text-base-content/55">
            Message bodies, session metadata, provider payloads, and anonymous references are excluded.
          </p>
        </div>

        <div class="mt-4 grid min-w-0 max-w-full gap-3 md:hidden">
          <article
            :for={row <- @explorer.rows}
            class="min-w-0 max-w-full rounded-lg border border-base-300 bg-base-100 p-4"
            data-conversation-id={row.session_public_id}
          >
            <div class="flex min-w-0 items-start justify-between gap-3">
              <div class="min-w-0">
                <h3 class="admin-technical-value truncate font-semibold">
                  {row.session_public_id}
                </h3>
                <p class="mt-1 text-xs text-base-content/55">
                  Last active {format_datetime(row.last_activity_at)}
                </p>
              </div>
              <.status value={row.outcome} compact />
            </div>
            <dl class="mt-4 grid grid-cols-2 gap-x-4 gap-y-3 text-sm">
              <div>
                <dt class="text-xs text-base-content/55">Session</dt>
                <dd class="mt-0.5"><.status value={row.session_status} compact /></dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Failures</dt>
                <dd class="mt-0.5 font-semibold">{row.failure_count}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Attempts</dt>
                <dd class="mt-0.5 font-semibold">{row.attempt_count}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Average latency</dt>
                <dd class="mt-0.5 font-semibold">{format_latency(row.average_latency_ms)}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Tokens</dt>
                <dd class="mt-0.5 font-semibold">{format_integer(total_tokens(row))}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Estimated cost</dt>
                <dd class="mt-0.5 font-semibold">
                  {format_money_micros(row.estimated_cost_micros)}
                </dd>
              </div>
            </dl>
            <div :if={row.diagnosis} class="mt-4">
              <.diagnosis diagnosis={row.diagnosis} compact />
            </div>
            <.link
              navigate={detail_path(@tenant.id, row, @filters)}
              class="btn btn-outline btn-sm mt-4 w-full"
            >
              Open conversation
            </.link>
          </article>
        </div>

        <div class="mt-4 hidden max-w-full overflow-x-auto rounded-lg border border-base-300 bg-base-100 md:block">
          <table class="table table-sm min-w-[92rem]">
            <thead>
              <tr>
                <th>Session</th>
                <th>Outcome</th>
                <th>Status</th>
                <th>Turns</th>
                <th>Attempts</th>
                <th>Failures</th>
                <th>Diagnosis</th>
                <th>Latency</th>
                <th>Tokens</th>
                <th>Estimated cost</th>
                <th>Last activity</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @explorer.rows} data-conversation-id={row.session_public_id}>
                <td class="admin-technical-value max-w-56 truncate font-semibold">
                  {row.session_public_id}
                </td>
                <td><.status value={row.outcome} compact /></td>
                <td><.status value={row.session_status} compact /></td>
                <td>{row.turn_count}</td>
                <td>{row.attempt_count}</td>
                <td>{row.failure_count}</td>
                <td class="w-80">
                  <.diagnosis :if={row.diagnosis} diagnosis={row.diagnosis} compact />
                  <span :if={!row.diagnosis} class="text-xs text-base-content/55">No failure</span>
                </td>
                <td>{format_latency(row.average_latency_ms)}</td>
                <td>{format_integer(total_tokens(row))}</td>
                <td>{format_money_micros(row.estimated_cost_micros)}</td>
                <td class="whitespace-nowrap">{format_datetime(row.last_activity_at)}</td>
                <td class="text-right">
                  <.link
                    navigate={detail_path(@tenant.id, row, @filters)}
                    class="btn btn-ghost btn-sm"
                  >
                    Open
                  </.link>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <.pagination
          page={@explorer.page.number}
          page_size={@explorer.page.size}
          previous={previous_path(@tenant.id, @filters)}
          next={next_path(@tenant.id, @filters, @explorer.page.has_more)}
          label="Conversations"
        />
      </section>
    </Layouts.app>
    """
  end

  defp filter_form(filters) do
    to_form(
      %{
        "id" => filters.session_public_id || "",
        "status" => filters.session_status || "",
        "outcome" => filters.outcome || "",
        "from" => date_value(filters.date_from),
        "to" => date_value(filters.date_to),
        "model" => filters.model || "",
        "route" => filters.route || "",
        "phase" => filters.phase || "",
        "min_tokens" => filters.min_tokens || "",
        "max_tokens" => filters.max_tokens || "",
        "min_cost_micros" => filters.min_cost_micros || "",
        "max_cost_micros" => filters.max_cost_micros || "",
        "sort" => filters.sort,
        "page_size" => filters.page_size
      },
      as: :filters
    )
  end

  defp conversations_path(tenant_id, filters) do
    filters = %{filters | cursor: nil, return_to: nil}
    ~p"/admin/tenants/#{tenant_id}/conversations?#{Filters.to_query_params(filters)}"
  end

  defp detail_path(tenant_id, row, filters) do
    return_to = conversations_path(tenant_id, filters)

    ~p"/admin/tenants/#{tenant_id}/conversations/#{row.session_public_id}?#{%{return_to: return_to}}"
  end

  defp previous_path(_tenant_id, %Filters{page: page}) when page <= 1, do: nil

  defp previous_path(tenant_id, filters) do
    conversations_path(tenant_id, %{filters | page: filters.page - 1, cursor: nil})
  end

  defp next_path(_tenant_id, _filters, false), do: nil

  defp next_path(tenant_id, filters, true) do
    conversations_path(tenant_id, %{filters | page: filters.page + 1, cursor: nil})
  end

  defp filter_summary(nil), do: "Loading tenant-scoped aggregate records"

  defp filter_summary(explorer) do
    "#{length(explorer.rows)} records on page #{explorer.page.number}"
  end

  defp filter_error_message(errors) do
    errors
    |> Enum.sort_by(fn {field, _messages} -> field end)
    |> Enum.map_join("; ", fn {field, messages} ->
      "#{field |> Atom.to_string() |> String.replace("_", " ")} #{Enum.join(messages, ", ")}"
    end)
  end

  defp status_options,
    do: [{"All statuses", ""}, {"Active", "active"}, {"Closed", "closed"}, {"Expired", "expired"}]

  defp outcome_options do
    [
      {"All outcomes", ""},
      {"Recovered", "recovered"},
      {"Failed", "failed"},
      {"Succeeded", "succeeded"},
      {"Active", "active"},
      {"Cancelled", "cancelled"},
      {"Unknown", "unknown"}
    ]
  end

  defp phase_options do
    [
      {"All phases", ""},
      {"Planner", "planner"},
      {"Tool orchestrator", "tool_orchestrator"},
      {"Tool", "tool"},
      {"Answer", "answer"},
      {"Final answer", "final_answer"},
      {"Compaction", "compaction"},
      {"Agent memory", "agent_memory"},
      {"Unknown", "unknown"}
    ]
  end

  defp sort_options do
    [
      {"Most recent", "recent"},
      {"Oldest", "oldest"},
      {"Highest latency", "latency_desc"},
      {"Most tokens", "tokens_desc"},
      {"Highest cost", "cost_desc"}
    ]
  end

  defp date_value(nil), do: ""
  defp date_value(date), do: Date.to_iso8601(date)
  defp total_tokens(row), do: row.input_tokens + row.output_tokens
  defp format_latency(nil), do: "-"
  defp format_latency(value), do: "#{value} ms"

  defp format_integer(value) when is_integer(value),
    do: value |> Integer.to_string() |> add_thousands_separators()

  defp add_thousands_separators(value) do
    value
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end
end
