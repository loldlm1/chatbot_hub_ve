defmodule ChatbotHubVeWeb.Admin.TenantsLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.Tenant
  alias ChatbotHubVeWeb.AdminAudit
  alias ChatbotHubVeWeb.AdminAuth

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    tenant = Tenants.get_tenant!(id)

    {:ok,
     socket
     |> assign(:page_title, tenant.name)
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:settings_json, safe_json(tenant.settings || %{}))
     |> assign(:tenant_form, to_form(Tenants.change_tenant(tenant)))
     |> assign(:origin_form, to_form(%{"origin" => ""}, as: :origin))
     |> load_tenant_data()}
  end

  @impl true
  def handle_event("update_tenant", %{"tenant" => attrs}, socket) do
    with :ok <- ensure_mutation(socket),
         {:ok, settings} <- parse_json_map(Map.get(attrs, "settings_json", "{}")) do
      attrs = attrs |> Map.take(["name", "status", "tier"]) |> Map.put("settings", settings)

      case Tenants.update_tenant(socket.assigns.tenant, attrs) do
        {:ok, tenant} ->
          AdminAudit.record_socket(socket, "admin.tenant.update",
            tenant_id: tenant.id,
            target_type: "tenant",
            target_id: tenant.id,
            metadata: %{status: tenant.status, tier: tenant.tier}
          )

          {:noreply,
           socket
           |> put_flash(:info, "Tenant updated.")
           |> assign(:tenant, tenant)
           |> assign(:scope, Tenants.scope_for_tenant(tenant))
           |> assign(:settings_json, safe_json(tenant.settings || %{}))
           |> assign(:tenant_form, to_form(Tenants.change_tenant(tenant)))
           |> load_tenant_data()}

        {:error, changeset} ->
          {:noreply, assign(socket, :tenant_form, to_form(changeset))}
      end
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}

      {:error, _json_reason} ->
        {:noreply, put_flash(socket, :error, "Settings must be a JSON object.")}
    end
  end

  def handle_event("add_origin", %{"origin" => %{"origin" => origin}}, socket) do
    with :ok <- ensure_mutation(socket) do
      case Tenants.add_origin(socket.assigns.scope, %{origin: origin}) do
        {:ok, tenant_origin} ->
          AdminAudit.record_socket(socket, "admin.tenant_origin.add",
            tenant_id: socket.assigns.tenant.id,
            target_type: "tenant_origin",
            target_id: tenant_origin.id,
            metadata: %{origin: tenant_origin.origin}
          )

          {:noreply, socket |> put_flash(:info, "Origin added.") |> load_tenant_data()}

        {:error, changeset} ->
          {:noreply, assign(socket, :origin_form, to_form(changeset))}
      end
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}
    end
  end

  def handle_event("disable_origin", %{"id" => id}, socket) do
    with :ok <- ensure_mutation(socket) do
      case Tenants.disable_origin(socket.assigns.scope, id) do
        {:ok, origin} ->
          AdminAudit.record_socket(socket, "admin.tenant_origin.disable",
            tenant_id: socket.assigns.tenant.id,
            target_type: "tenant_origin",
            target_id: origin.id,
            metadata: %{origin: origin.origin}
          )

          {:noreply, socket |> put_flash(:info, "Origin disabled.") |> load_tenant_data()}

        {:error, :not_found} ->
          {:noreply, put_flash(socket, :error, "Origin not found.")}
      end
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}
    end
  end

  defp load_tenant_data(socket) do
    socket
    |> assign(:origins, Tenants.list_origins(socket.assigns.scope))
    |> assign(:summary, AdminOperations.tenant_summary(socket.assigns.tenant))
  end

  defp ensure_mutation(socket) do
    if AdminAuth.can_mutate?(socket), do: :ok, else: {:error, :forbidden}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header title={@tenant.name} subtitle={@tenant.public_id} back={~p"/admin/tenants"}>
        <:actions>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/api-keys"} class="btn btn-outline btn-sm">
            API keys
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/connections"}
            class="btn btn-outline btn-sm"
          >
            Connections
          </.link>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/catalog"} class="btn btn-outline btn-sm">
            Catalog
          </.link>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/rag"} class="btn btn-outline btn-sm">
            RAG
          </.link>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/activity"} class="btn btn-outline btn-sm">
            Activity
          </.link>
        </:actions>
      </.admin_header>

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <.stat
          label="Catalog products"
          value={total_count(@summary.catalog_products)}
          href={~p"/admin/tenants/#{@tenant.id}/catalog"}
        />
        <.stat
          label="RAG chunks"
          value={total_count(@summary.rag_chunks)}
          href={~p"/admin/tenants/#{@tenant.id}/rag"}
        />
        <.stat
          label="API keys"
          value={total_count(@summary.api_keys)}
          href={~p"/admin/tenants/#{@tenant.id}/api-keys"}
        />
        <.stat
          label="Connections"
          value={total_count(@summary.connections)}
          href={~p"/admin/tenants/#{@tenant.id}/connections"}
        />
      </div>

      <div class="grid gap-4 lg:grid-cols-2">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Tenant settings</h2>
          <.form :let={f} for={@tenant_form} phx-submit="update_tenant" class="mt-4 space-y-4">
            <.input
              field={f[:name]}
              label="Name"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:status]}
              type="select"
              label="Status"
              options={Tenant.statuses()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:tier]}
              type="select"
              label="Tier"
              options={Tenant.tiers()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <label class="form-control">
              <span class="label-text">Settings JSON</span>
              <textarea
                name="tenant[settings_json]"
                class="textarea textarea-bordered min-h-32 font-mono text-xs"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              >{@settings_json}</textarea>
            </label>
            <button
              :if={AdminAuth.can_mutate?(@current_operator)}
              type="submit"
              class="btn btn-primary btn-sm"
            >
              Save tenant
            </button>
          </.form>
        </section>

        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Widget origins</h2>
          <.form :let={f} for={@origin_form} phx-submit="add_origin" class="mt-4 flex gap-2">
            <.input
              field={f[:origin]}
              label="Origin"
              placeholder="https://store.example.com"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <button
              :if={AdminAuth.can_mutate?(@current_operator)}
              type="submit"
              class="btn btn-primary mt-6"
            >
              Add
            </button>
          </.form>

          <table class="table table-sm mt-4">
            <tbody>
              <tr :for={origin <- @origins}>
                <td class="font-mono text-xs">{origin.origin}</td>
                <td><.badge value={origin.status} /></td>
                <td class="text-right">
                  <button
                    :if={AdminAuth.can_mutate?(@current_operator) && origin.status == "active"}
                    class="btn btn-ghost btn-xs"
                    phx-click="disable_origin"
                    phx-value-id={origin.id}
                  >
                    Disable
                  </button>
                </td>
              </tr>
              <tr :if={@origins == []}>
                <td class="text-base-content/60">No widget origins configured.</td>
                <td></td>
                <td></td>
              </tr>
            </tbody>
          </table>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
