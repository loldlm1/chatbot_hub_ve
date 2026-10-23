defmodule AgenticAssistantPlatformVeWeb.Admin.AgentRunsLive.Index do
  use AgenticAssistantPlatformVeWeb, :live_view
  alias AgenticAssistantPlatformVe.AgentRuntime.Traces
  alias AgenticAssistantPlatformVeWeb.Admin.AgentRunsLive.ScopeUI

  @impl true
  def mount(_, session, socket) do
    {:ok,
     socket
     |> put_private(:trace_owner, ScopeUI.owner(session))
     |> assign(page_title: "Agent executions", choices: ScopeUI.choices(), selector: "", runs: [])}
  end

  @impl true
  def handle_params(params, _, socket) do
    selector = params["scope"] || ""

    rows =
      with {:ok, scope} <- ScopeUI.parse(selector),
           {:ok, rows} <- Traces.owner_list(socket.private.trace_owner, scope),
           do: rows,
           else: (_ -> [])

    {:noreply, assign(socket, selector: selector, runs: rows)}
  end

  @impl true
  def handle_event("scope", %{"scope" => value}, socket),
    do: {:noreply, push_patch(socket, to: ~p"/admin/agent-runs?#{%{scope: value}}")}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      section={:admin}
    >
      <h1 class="text-2xl font-semibold">Agent executions</h1>
      <p>
        Read-only monitoring. Content is filtered, expires within 30 days, and loads only on explicit expansion.
      </p>
      <form phx-change="scope" id="agent-run-scope">
        <.input
          type="select"
          name="scope"
          label="Owner scope"
          value={@selector}
          options={@choices}
          prompt="Select a tenant or organization"
        />
      </form>
      <div class="overflow-x-auto">
        <table class="table" id="agent-runs">
          <thead>
            <tr>
              <th>Run</th>
              <th>Profile / purpose</th>
              <th>Status</th>
              <th>Calls / tools / children</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={run <- @runs}>
              <td>
                <.link navigate={~p"/admin/agent-runs/#{run.id}?#{%{scope: @selector}}"}>
                  {run.id}
                </.link>
              </td>
              <td>{run.profile} / {run.purpose}</td>
              <td>{run.status}</td>
              <td>{run.provider_calls} / {run.tool_calls} / {run.child_count}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.app>
    """
  end
end
