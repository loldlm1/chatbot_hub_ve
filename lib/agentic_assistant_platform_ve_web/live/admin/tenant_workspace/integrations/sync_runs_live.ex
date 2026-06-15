defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.Integrations.SyncRunsLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    {:ok,
     socket
     |> assign(:page_title, "Sync Runs")
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:sync_form, to_form(%{"connection_setting_id" => ""}, as: :sync))
     |> load_sync_data()}
  end

  @impl true
  def handle_event(
        "sync_now",
        %{"sync" => %{"connection_setting_id" => connection_setting_id}},
        socket
      ) do
    with {:ok, _job} <-
           AdminOperations.enqueue_catalog_sync(socket.assigns.scope, connection_setting_id) do
      AdminAudit.record_socket(socket, "admin.catalog_sync.enqueue",
        tenant_id: socket.assigns.tenant.id,
        target_type: "ecommerce_connection_setting",
        target_id: connection_setting_id
      )

      {:noreply, socket |> put_flash(:info, "Catalog sync job enqueued.") |> load_sync_data()}
    else
      {:error, :missing_credential} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Connection needs a stored credential or configured external env fallback before sync can be enqueued."
         )}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not enqueue sync job.")}
    end
  end

  defp load_sync_data(socket) do
    socket
    |> assign(
      :connections,
      Ecommerce.list_connection_settings(socket.assigns.scope, status: "active")
    )
    |> assign(:sync_runs, AdminOperations.list_sync_runs(socket.assigns.scope))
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
        title="Catalog sync runs"
        subtitle={"#{@tenant.name} · durable read-only catalog ingestion"}
        back={~p"/admin/tenants/#{@tenant.id}/integrations/connections"}
      >
        <:actions>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/knowledge/catalog"}
            class="btn btn-outline btn-sm"
          >
            Catalog
          </.link>
        </:actions>
      </.admin_header>

      <section class="border-b border-base-300 pb-8" aria-labelledby="sync-now-title">
        <h2 id="sync-now-title" class="font-semibold">Sync now</h2>
        <.form
          :let={f}
          for={@sync_form}
          phx-submit="sync_now"
          class="mt-4 flex flex-col gap-3 sm:flex-row sm:items-end"
        >
          <.input
            field={f[:connection_setting_id]}
            type="select"
            label="Connection"
            options={connection_options(@connections)}
          />
          <button
            type="submit"
            class="btn btn-primary btn-sm w-full sm:w-auto"
            disabled={@connections == []}
          >
            Enqueue sync
          </button>
        </.form>
        <p class="mt-2 text-xs text-base-content/60">
          Sync jobs resolve credentials server-side. Tokens are never stored in Oban args.
        </p>
      </section>

      <section aria-labelledby="sync-history-title">
        <div>
          <h2 id="sync-history-title" class="font-semibold">Sync history</h2>
          <p class="mt-1 text-sm text-base-content/60">
            Bounded operational counts and safe failure categories.
          </p>
        </div>

        <div :if={@sync_runs != []} class="mt-4 grid gap-3 md:hidden">
          <article
            :for={run <- @sync_runs}
            class="rounded-lg border border-base-300 bg-base-100 p-3"
            data-sync-run={run.id}
          >
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <h3 class="font-semibold">
                  {run.ecommerce_connection_setting && run.ecommerce_connection_setting.name}
                </h3>
                <p class="mt-1 text-xs text-base-content/60">
                  Started {format_datetime(run.started_at)}
                </p>
              </div>
              <.badge value={run.status} />
            </div>
            <dl class="mt-3 grid grid-cols-2 gap-3 text-sm">
              <div>
                <dt class="text-xs text-base-content/55">Seen</dt>
                <dd class="mt-0.5 font-medium">{run.products_seen}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Inserted / updated</dt>
                <dd class="mt-0.5 font-medium">
                  {run.products_inserted} / {run.products_updated}
                </dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Deleted</dt>
                <dd class="mt-0.5 font-medium">{run.products_soft_deleted}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Safe error</dt>
                <dd class="mt-0.5 break-words font-medium">{run.error_type || "Unavailable"}</dd>
              </div>
            </dl>
          </article>
        </div>

        <div :if={@sync_runs != []} class="mt-4 hidden overflow-x-auto md:block">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Status</th>
                <th>Connection</th>
                <th>Seen</th>
                <th>Inserted</th>
                <th>Updated</th>
                <th>Deleted</th>
                <th>Error</th>
                <th>Started</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={run <- @sync_runs}>
                <td><.badge value={run.status} /></td>
                <td>{run.ecommerce_connection_setting && run.ecommerce_connection_setting.name}</td>
                <td>{run.products_seen}</td>
                <td>{run.products_inserted}</td>
                <td>{run.products_updated}</td>
                <td>{run.products_soft_deleted}</td>
                <td class="max-w-64 truncate">{run.error_type}</td>
                <td>{format_datetime(run.started_at)}</td>
              </tr>
            </tbody>
          </table>
        </div>

        <.state_panel
          :if={@sync_runs == []}
          kind={:empty}
          title="No sync runs"
          message="Choose an active connection above to enqueue the first durable catalog sync."
        />
      </section>
    </Layouts.app>
    """
  end

  defp connection_options(connections) do
    Enum.map(connections, &{&1.name, &1.id})
  end
end
