defmodule ChatbotHubVeWeb.Admin.TenantsLive.Index do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Tenants.Tenant

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Tenants")
     |> assign(:filters, %{})
     |> load_tenants()}
  end

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    {:noreply, socket |> assign(:filters, clean_filters(filters)) |> load_tenants()}
  end

  defp load_tenants(socket) do
    assign(socket, :rows, AdminOperations.list_tenant_rows(Map.to_list(socket.assigns.filters)))
  end

  defp clean_filters(filters) do
    filters
    |> Map.take(["status", "tier"])
    |> Map.new(fn {key, value} -> {String.to_atom(key), value} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header title="Tenants" subtitle="Hub tenant records and widget origins" />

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
end
