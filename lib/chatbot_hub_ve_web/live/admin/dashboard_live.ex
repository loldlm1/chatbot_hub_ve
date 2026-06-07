defmodule ChatbotHubVeWeb.Admin.DashboardLive do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Tenants

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Admin Dashboard")
     |> assign(:summary, AdminOperations.dashboard_summary())
     |> assign(:tenants, Tenants.list_tenants() |> Enum.take(8))}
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
      <.admin_header
        title="Operations dashboard"
        subtitle="Safe hub-wide summaries without transcript or secret exposure"
      />

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <.stat label="Tenants" value={total_count(@summary.tenants)} href={~p"/admin/tenants"} />
        <.stat label="API keys" value={total_count(@summary.api_keys)} />
        <.stat label="Catalog products" value={total_count(@summary.catalog_products)} />
        <.stat label="RAG chunks" value={total_count(@summary.rag_chunks)} />
        <.stat label="Usage rollups" value={total_count(@summary.usage_rollups)} />
        <.stat label="Economics" value="Calculator" href={~p"/admin/economics"} />
        <.stat label="Expired messages" value={@summary.retention_backlog.expired_messages} />
        <.stat label="Stale sessions" value={@summary.retention_backlog.stale_sessions} />
        <.stat
          label="Embedding serving"
          value={if @summary.embedding_runtime.serving_running, do: "Running", else: "Stopped"}
        />
      </div>

      <div class="grid gap-4 lg:grid-cols-3">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Tenant status</h2>
          <.count_table rows={@summary.tenants} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">LLM attempts</h2>
          <.count_table rows={@summary.llm_attempts} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Oban jobs</h2>
          <.count_table rows={Map.new(@summary.jobs, &{"#{&1.queue}:#{&1.state}", &1.count})} />
          <.link navigate={~p"/admin/system/jobs"} class="mt-3 inline-block text-sm text-primary">
            Open jobs
          </.link>
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Embedding runtime</h2>
          <dl class="mt-3 space-y-2 text-sm">
            <div class="flex justify-between gap-4">
              <dt class="text-base-content/60">Provider</dt>
              <dd class="font-mono text-xs">{@summary.embedding_runtime.provider}</dd>
            </div>
            <div class="flex justify-between gap-4">
              <dt class="text-base-content/60">Model</dt>
              <dd class="max-w-48 truncate font-mono text-xs">{@summary.embedding_runtime.model}</dd>
            </div>
            <div class="flex justify-between gap-4">
              <dt class="text-base-content/60">Semantic expected</dt>
              <dd><.badge value={to_string(@summary.embedding_runtime.semantic_expected)} /></dd>
            </div>
          </dl>
        </section>
      </div>

      <section class="rounded-lg border border-base-300 bg-base-100">
        <div class="border-b border-base-300 p-4">
          <h2 class="font-semibold">Recent tenants</h2>
        </div>
        <table class="table table-sm">
          <thead>
            <tr>
              <th>Name</th>
              <th>Public ID</th>
              <th>Status</th>
              <th>Tier</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={tenant <- @tenants}>
              <td>{tenant.name}</td>
              <td class="font-mono text-xs">{tenant.public_id}</td>
              <td><.badge value={tenant.status} /></td>
              <td>{tenant.tier}</td>
              <td class="text-right">
                <.link navigate={~p"/admin/tenants/#{tenant.id}"} class="btn btn-ghost btn-xs">
                  Open
                </.link>
              </td>
            </tr>
            <tr :if={@tenants == []}>
              <td colspan="5" class="text-base-content/60">No tenants yet.</td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end
end
