defmodule AgenticAssistantPlatformVeWeb.Admin.System.JobsLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations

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
          <button type="button" class="btn btn-outline btn-sm" phx-click="refresh">
            Refresh
          </button>
        </:actions>
      </.admin_header>

      <section class="border-b border-base-300 pb-8" aria-labelledby="queue-summary-title">
        <div>
          <h2 id="queue-summary-title" class="font-semibold">Queue summary</h2>
          <p class="mt-1 text-sm text-base-content/60">
            Aggregate state only. Job arguments are not exposed.
          </p>
        </div>
        <div :if={@job_counts != []} class="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
          <article
            :for={row <- @job_counts}
            class="rounded-lg border border-base-300 bg-base-100 p-3"
          >
            <div class="flex items-start justify-between gap-3">
              <h3 class="font-semibold">{row.queue}</h3>
              <.badge value={row.state} />
            </div>
            <p class="mt-3 text-2xl font-semibold">{row.count}</p>
          </article>
        </div>
        <.state_panel
          :if={@job_counts == []}
          kind={:empty}
          title="No jobs"
          message="No Oban queue state is currently stored."
        />
      </section>

      <section aria-labelledby="failed-jobs-title">
        <div>
          <h2 id="failed-jobs-title" class="font-semibold">Recent failed jobs</h2>
          <p class="mt-1 text-sm text-base-content/60">
            Read-only safe worker, queue, attempt, and error summaries.
          </p>
        </div>

        <div :if={@failed_jobs != []} class="mt-4 grid gap-3 md:hidden">
          <article
            :for={job <- @failed_jobs}
            class="rounded-lg border border-base-300 bg-base-100 p-3"
            data-job-id={job.id}
          >
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <h3 class="break-all font-mono text-xs font-semibold">{job.worker}</h3>
                <p class="mt-1 text-xs text-base-content/60">
                  Job {job.id} · {job.queue}
                </p>
              </div>
              <.badge value={job.state} />
            </div>
            <dl class="mt-3 grid gap-3 text-sm">
              <div>
                <dt class="text-xs text-base-content/55">Attempt</dt>
                <dd class="mt-0.5 font-medium">{job.attempt}/{job.max_attempts}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Safe error</dt>
                <dd class="mt-0.5 break-words font-medium">{latest_error(job.errors)}</dd>
              </div>
            </dl>
          </article>
        </div>

        <div :if={@failed_jobs != []} class="mt-4 hidden overflow-x-auto md:block">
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
            </tbody>
          </table>
        </div>

        <.state_panel
          :if={@failed_jobs == []}
          kind={:empty}
          title="No recent failed jobs"
          message="No failed, cancelled, or discarded jobs are present in the bounded window."
        />
      </section>
    </Layouts.app>
    """
  end

  defp latest_error([]), do: "-"
  defp latest_error([error | _errors]), do: error["error"] || "-"
end
