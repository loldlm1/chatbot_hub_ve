defmodule AgenticAssistantPlatformVeWeb.Admin.AgentRunsLive.Show do
  use AgenticAssistantPlatformVeWeb, :live_view
  alias AgenticAssistantPlatformVe.AgentRuntime.Traces
  alias AgenticAssistantPlatformVeWeb.Admin.AgentRunsLive.ScopeUI

  @impl true
  def mount(_, session, socket) do
    {:ok,
     socket
     |> put_private(:trace_owner, ScopeUI.owner(session))
     |> assign(page_title: "Agent execution", trace: nil, content: %{}, selector: "")}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _, socket) do
    with {:ok, scope} <- ScopeUI.parse(params["scope"]),
         {:ok, trace} <- Traces.owner_show(socket.private.trace_owner, scope, id) do
      {:noreply,
       socket
       |> put_private(:trace_scope, scope)
       |> assign(trace: trace, content: %{}, selector: params["scope"])}
    else
      _ ->
        {:noreply,
         socket
         |> put_flash(:error, "Execution unavailable in this scope.")
         |> push_navigate(to: ~p"/admin/agent-runs")}
    end
  end

  @impl true
  def handle_event("content", %{"event" => event}, socket) do
    case Traces.owner_content(
           socket.private.trace_owner,
           socket.private.trace_scope,
           socket.assigns.trace.run.id,
           event
         ) do
      {:ok, content} ->
        {:noreply, assign(socket, :content, Map.put(socket.assigns.content, event, content))}

      _ ->
        {:noreply,
         socket
         |> assign(:content, %{})
         |> put_flash(:error, "Content expired or access changed.")}
    end
  end

  def handle_event("close-content", _, socket), do: {:noreply, assign(socket, :content, %{})}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      section={:admin}
    >
      <div :if={@trace} id="agent-run-detail" class="space-y-5">
        <.link navigate={~p"/admin/agent-runs?#{%{scope: @selector}}"}>Back to executions</.link>
        <h1 class="break-words text-xl font-semibold">{@trace.run.id}</h1>
        <p>
          {@trace.run.profile} / {@trace.run.purpose} · {@trace.run.status} · {@trace.run.duration_ms} ms
        </p>
        <p>
          Calls {@trace.run.provider_calls} · tools {@trace.run.tool_calls} · children {@trace.run.child_count}
        </p>
        <details :for={child <- @trace.children}>
          <summary>Read-only child · {child.status}</summary>
          <p class="break-words">{child.id} · {child.duration_ms} ms</p>
        </details>
        <section aria-label="Provider usage and allowance" class="overflow-x-auto">
          <table class="table">
            <thead>
              <tr>
                <th>Provider / model</th>
                <th>Status</th>
                <th>Input / output</th>
                <th>Usage source</th>
                <th>Latency</th>
                <th>Allowance USD micros</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={d <- @trace.dispatches}>
                <td>{d.provider} / {d.model} / {d.reasoning}</td>
                <td>{d.status} {d.outcome}</td>
                <td>{observed(d.input_tokens)} / {observed(d.output_tokens)}</td>
                <td>{d.usage_source}</td>
                <td>{observed(d.latency_ms)} ms</td>
                <td>
                  Reserved {observed(d.reserved_micros)} · actual {observed(d.actual_micros)} · {d.allowance_status ||
                    "not applicable"}
                </td>
              </tr>
            </tbody>
          </table>
        </section>
        <section aria-label="Approval and effect status">
          <p :for={a <- @trace.approvals}>Approval {a.id} · {a.status} · expires {a.expires_at}</p>
          <p :for={e <- @trace.effects}>
            Effect {e.id} · {e.status} · {e.evidence_source || "no authoritative receipt"}
          </p>
          <p :if={Enum.any?(@trace.effects, &(&1.status in ["unknown", "dispatching"]))}>
            Uncertain effects require current native staff permission and a native receipt. This monitor cannot approve, repeat or reconcile a commerce operation.
          </p>
        </section>
        <button
          :if={map_size(@content) > 0}
          type="button"
          class="btn btn-outline btn-sm"
          phx-click="close-content"
        >
          Close retained content
        </button>
        <ol class="space-y-3" aria-label="Execution timeline">
          <li :for={event <- @trace.events} class="rounded-lg border p-3" id={"run-event-#{event.id}"}>
            <p>
              {event.at} · {event.kind} · {event.data["name"]} {event.data["phase"] ||
                event.data["status"]}
            </p>
            <span :if={event.run_id != @trace.run.id}>Read-only child event</span>
            <button
              :if={event.content_available && !Map.has_key?(@content, to_string(event.id))}
              type="button"
              class="btn btn-outline btn-sm"
              phx-click="content"
              phx-value-event={event.id}
            >
              Expand filtered content
            </button>
            <div :if={Map.has_key?(@content, to_string(event.id))}>
              <p>
                Filtered content{if @content[to_string(event.id)].truncated,
                  do: " · truncated",
                  else: ""}
              </p>
              <pre class="whitespace-pre-wrap break-words text-sm">{Jason.encode!(@content[to_string(event.id)].body, pretty: true)}</pre>
            </div>
          </li>
        </ol>
      </div>
    </Layouts.app>
    """
  end

  defp observed(nil), do: "unknown"
  defp observed(value), do: value
end
