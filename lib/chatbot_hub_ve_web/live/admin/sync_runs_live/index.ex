defmodule ChatbotHubVeWeb.Admin.SyncRunsLive.Index do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVeWeb.AdminAudit
  alias ChatbotHubVeWeb.AdminAuth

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
    with :ok <- ensure_mutation(socket),
         {:ok, _job} <-
           AdminOperations.enqueue_catalog_sync(socket.assigns.scope, connection_setting_id) do
      AdminAudit.record_socket(socket, "admin.catalog_sync.enqueue",
        tenant_id: socket.assigns.tenant.id,
        target_type: "ecommerce_connection_setting",
        target_id: connection_setting_id
      )

      {:noreply, socket |> put_flash(:info, "Catalog sync job enqueued.") |> load_sync_data()}
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot enqueue sync.")}

      {:error, :missing_runtime_env_var} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Connection needs a runtime_env_var setting before sync can be enqueued."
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

  defp ensure_mutation(socket) do
    if AdminAuth.can_mutate?(socket), do: :ok, else: {:error, :forbidden}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header
        title="Catalog sync runs"
        subtitle={@tenant.name}
        back={~p"/admin/tenants/#{@tenant.id}/catalog"}
      />

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <h2 class="font-semibold">Sync now</h2>
        <.form
          :let={f}
          for={@sync_form}
          phx-submit="sync_now"
          class="mt-4 flex flex-wrap items-end gap-3"
        >
          <.input
            field={f[:connection_setting_id]}
            type="select"
            label="Connection"
            options={connection_options(@connections)}
          />
          <button
            type="submit"
            class="btn btn-primary btn-sm"
            disabled={!AdminAuth.can_mutate?(@current_operator) || @connections == []}
          >
            Enqueue sync
          </button>
        </.form>
        <p class="mt-2 text-xs text-base-content/60">
          Sync jobs read the runtime token from the configured environment variable. Raw provider tokens are never stored in the database.
        </p>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100">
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
            <tr :if={@sync_runs == []}>
              <td colspan="8" class="text-base-content/60">No sync runs yet.</td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end

  defp connection_options(connections) do
    Enum.map(connections, &{&1.name, &1.id})
  end
end
