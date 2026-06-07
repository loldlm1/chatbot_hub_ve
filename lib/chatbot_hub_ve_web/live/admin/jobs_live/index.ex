defmodule ChatbotHubVeWeb.Admin.JobsLive.Index do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Jobs")
     |> load_jobs()}
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply, load_jobs(socket)}
  end

  defp load_jobs(socket) do
    socket
    |> assign(:job_counts, AdminOperations.job_counts())
    |> assign(:failed_jobs, AdminOperations.recent_failed_jobs())
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      section={:admin}
    >
      <.admin_header title="Oban jobs" subtitle="Read-only queue and failure summary">
        <:actions>
          <button class="btn btn-outline btn-sm" phx-click="refresh">Refresh</button>
        </:actions>
      </.admin_header>

      <section class="rounded-lg border border-base-300 bg-base-100">
        <table class="table table-sm">
          <thead>
            <tr>
              <th>Queue</th>
              <th>State</th>
              <th>Count</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @job_counts}>
              <td>{row.queue}</td>
              <td><.badge value={row.state} /></td>
              <td>{row.count}</td>
            </tr>
            <tr :if={@job_counts == []}>
              <td colspan="3" class="text-base-content/60">No jobs yet.</td>
            </tr>
          </tbody>
        </table>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100">
        <div class="border-b border-base-300 p-4">
          <h2 class="font-semibold">Recent failed jobs</h2>
        </div>
        <table class="table table-sm">
          <thead>
            <tr>
              <th>ID</th>
              <th>Worker</th>
              <th>Queue</th>
              <th>State</th>
              <th>Attempt</th>
              <th>Error</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={job <- @failed_jobs}>
              <td>{job.id}</td>
              <td class="text-xs">{job.worker}</td>
              <td>{job.queue}</td>
              <td><.badge value={job.state} /></td>
              <td>{job.attempt}/{job.max_attempts}</td>
              <td class="max-w-96 truncate">{latest_error(job.errors)}</td>
            </tr>
            <tr :if={@failed_jobs == []}>
              <td colspan="6" class="text-base-content/60">No failed jobs.</td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end

  defp latest_error([]), do: "-"
  defp latest_error([error | _errors]), do: error["error"] || "-"
end
