defmodule ChatbotHubVeWeb.Admin.TenantsLive.Index do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.Tenant
  alias ChatbotHubVe.Widget
  alias ChatbotHubVeWeb.AdminAudit
  alias ChatbotHubVeWeb.AdminAuth

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Tenants")
     |> assign(:filters, %{})
     |> assign(:tenant_form, new_tenant_form())
     |> load_tenants()}
  end

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    {:noreply, socket |> assign(:filters, clean_filters(filters)) |> load_tenants()}
  end

  def handle_event("validate_tenant", %{"tenant" => attrs}, socket) do
    {:noreply, assign(socket, :tenant_form, new_tenant_form(attrs, :validate))}
  end

  def handle_event("create_tenant", %{"tenant" => attrs}, socket) do
    with :ok <- ensure_mutation(socket),
         {:ok, tenant} <- Tenants.create_tenant(clean_tenant_attrs(attrs)),
         {:ok, _settings} <- Widget.get_or_create_settings(Tenants.scope_for_tenant(tenant)) do
      AdminAudit.record_socket(socket, "admin.tenant.create",
        tenant_id: tenant.id,
        target_type: "tenant",
        target_id: tenant.id,
        metadata: %{status: tenant.status, tier: tenant.tier}
      )

      {:noreply,
       socket
       |> put_flash(:info, "Tenant created. Add origins, keys, and connection settings next.")
       |> push_navigate(to: ~p"/admin/tenants/#{tenant.id}")}
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :tenant_form, to_form(changeset, as: :tenant))}
    end
  end

  defp load_tenants(socket) do
    assign(socket, :rows, AdminOperations.list_tenant_rows(Map.to_list(socket.assigns.filters)))
  end

  defp ensure_mutation(socket) do
    if AdminAuth.can_mutate?(socket), do: :ok, else: {:error, :forbidden}
  end

  defp clean_tenant_attrs(attrs) do
    attrs
    |> Map.take(["name", "status", "tier"])
    |> Map.put("settings", %{})
  end

  defp new_tenant_form(attrs \\ %{}, action \\ nil) do
    attrs
    |> Tenants.change_new_tenant()
    |> Map.put(:action, action)
    |> to_form(as: :tenant)
  end

  defp clean_filters(filters) do
    filters
    |> Map.take(["status", "tier"])
    |> Map.new(fn {key, value} -> {tenant_filter_key(key), value} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp tenant_filter_key("status"), do: :status
  defp tenant_filter_key("tier"), do: :tier

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header title="Tenants" subtitle="Hub tenant records and widget origins" />

      <section class="grid gap-4 lg:grid-cols-[minmax(0,1fr)_420px]">
        <div class="rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="flex flex-col gap-1">
            <h2 class="font-semibold">Create tenant</h2>
            <p class="text-sm text-base-content/60">
              Provision the tenant shell first, then configure origins, widget tokens, and e-commerce
              connection settings from the tenant detail page.
            </p>
          </div>

          <.form
            :let={f}
            :if={AdminAuth.can_mutate?(@current_operator)}
            for={@tenant_form}
            phx-change="validate_tenant"
            phx-submit="create_tenant"
            class="mt-4 grid gap-3 md:grid-cols-[minmax(0,1fr)_160px_160px_auto]"
          >
            <.input field={f[:name]} label="Name" placeholder="Store name" />
            <.input
              field={f[:tier]}
              type="select"
              label="Tier"
              options={tenant_option_labels(Tenant.tiers())}
            />
            <.input
              field={f[:status]}
              type="select"
              label="Status"
              options={tenant_option_labels(Tenant.statuses())}
            />
            <button type="submit" class="btn btn-primary mt-6">Create</button>
          </.form>

          <div
            :if={!AdminAuth.can_mutate?(@current_operator)}
            class="mt-4 rounded-lg border border-base-300 bg-base-200/70 p-3 text-sm text-base-content/70"
          >
            Viewer role can inspect tenants but cannot create or update them.
          </div>
        </div>

        <div class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Onboarding order</h2>
          <ol class="mt-3 space-y-2 text-sm text-base-content/70">
            <li><span class="font-semibold text-base-content">1.</span> Create the tenant shell.</li>
            <li><span class="font-semibold text-base-content">2.</span> Add storefront origins.</li>
            <li>
              <span class="font-semibold text-base-content">3.</span> Generate a widget token once.
            </li>
            <li>
              <span class="font-semibold text-base-content">4.</span>
              Add connection settings and run catalog sync.
            </li>
          </ol>
        </div>
      </section>

      <.form
        :let={f}
        for={%{}}
        as={:filters}
        phx-change="filter"
        class="flex flex-wrap gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
      >
        <.input
          field={f[:status]}
          type="select"
          label="Status"
          options={select_options("All", Tenant.statuses())}
          value={@filters[:status] || ""}
        />
        <.input
          field={f[:tier]}
          type="select"
          label="Tier"
          options={select_options("All", Tenant.tiers())}
          value={@filters[:tier] || ""}
        />
      </.form>

      <section class="rounded-lg border border-base-300 bg-base-100">
        <table class="table table-sm">
          <thead>
            <tr>
              <th>Name</th>
              <th>Public ID</th>
              <th>Status</th>
              <th>Tier</th>
              <th>Origins</th>
              <th>Inserted</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @rows}>
              <td>{row.tenant.name}</td>
              <td class="font-mono text-xs">{row.tenant.public_id}</td>
              <td><.badge value={row.tenant.status} /></td>
              <td>{row.tenant.tier}</td>
              <td>{row.origin_count}</td>
              <td>{format_datetime(row.tenant.inserted_at)}</td>
              <td class="text-right">
                <.link navigate={~p"/admin/tenants/#{row.tenant.id}"} class="btn btn-ghost btn-xs">
                  Open
                </.link>
              </td>
            </tr>
            <tr :if={@rows == []}>
              <td colspan="7" class="text-base-content/60">No tenants match these filters.</td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end

  defp select_options(label, values),
    do: [{label, ""} | Enum.map(values, &{String.capitalize(&1), &1})]

  defp tenant_option_labels(values), do: Enum.map(values, &{String.capitalize(&1), &1})
end
