defmodule AgenticAssistantPlatformVeWeb.Admin.OrganizationsLive.Index do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Organizations")
     |> assign(:filters, %{})
     |> assign(:organization_form, new_organization_form())
     |> load_organizations()}
  end

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    {:noreply, socket |> assign(:filters, clean_filters(filters)) |> load_organizations()}
  end

  def handle_event("validate_organization", %{"organization" => attrs}, socket) do
    {:noreply, assign(socket, :organization_form, new_organization_form(attrs, :validate))}
  end

  def handle_event("create_organization", %{"organization" => attrs}, socket) do
    case Organizations.create_organization(clean_organization_attrs(attrs)) do
      {:ok, organization} ->
        AdminAudit.record_socket(socket, "admin.organization.create",
          target_type: "organization",
          target_id: organization.id,
          metadata: %{status: organization.status, kind: organization.kind}
        )

        {:noreply,
         socket
         |> put_flash(:info, "Organization created. Add tenant memberships and origins next.")
         |> push_navigate(to: ~p"/admin/organizations/#{organization.id}")}

      {:error, changeset} ->
        {:noreply, assign(socket, :organization_form, to_form(changeset, as: :organization))}
    end
  end

  defp load_organizations(socket) do
    assign(
      socket,
      :rows,
      AdminOperations.list_organization_rows(Map.to_list(socket.assigns.filters))
    )
  end

  defp clean_organization_attrs(attrs) do
    attrs
    |> Map.take(["name", "status", "kind"])
    |> Map.put("settings", %{})
    |> Map.put("metadata", %{})
  end

  defp new_organization_form(attrs \\ %{}, action \\ nil) do
    attrs
    |> Organizations.change_new_organization()
    |> Map.put(:action, action)
    |> to_form(as: :organization)
  end

  defp clean_filters(filters) do
    filters
    |> Map.take(["status", "kind"])
    |> Map.new(fn {key, value} -> {organization_filter_key(key), value} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp organization_filter_key("status"), do: :status
  defp organization_filter_key("kind"), do: :kind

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
        title="Organizations"
        subtitle="Malls, franchises, and networks that can group tenants and agentic assistants"
      />

      <section class="grid min-w-0 gap-4 lg:grid-cols-[minmax(0,1fr)_420px]">
        <div class="min-w-0 rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="flex flex-col gap-1">
            <h2 class="font-semibold">Create organization</h2>
            <p class="text-sm text-base-content/60">
              Create the organization shell first. Tenant memberships, allowed origins, and future
              organization assistants are configured from the organization workspace.
            </p>
          </div>

          <.form
            :let={f}
            for={@organization_form}
            phx-change="validate_organization"
            phx-submit="create_organization"
            class="mt-4 grid gap-3 md:grid-cols-[minmax(0,1fr)_160px_160px_auto]"
          >
            <.input field={f[:name]} label="Name" placeholder="Mall or franchise name" />
            <.input
              field={f[:kind]}
              type="select"
              label="Kind"
              options={option_labels(Organization.kinds())}
            />
            <.input
              field={f[:status]}
              type="select"
              label="Status"
              options={option_labels(Organization.statuses())}
            />
            <button type="submit" class="btn btn-primary mt-6">Create</button>
          </.form>
        </div>

        <div class="min-w-0 rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Scope discipline</h2>
          <ul class="mt-3 space-y-2 text-sm text-base-content/70">
            <li>Tenants can belong to more than one organization.</li>
            <li>Organization assistants search only explicit knowledge scopes.</li>
            <li>Origins are organization allowlists, not tenant API authorization.</li>
          </ul>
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
          options={select_options("All", Organization.statuses())}
          value={@filters[:status] || ""}
        />
        <.input
          field={f[:kind]}
          type="select"
          label="Kind"
          options={select_options("All", Organization.kinds())}
          value={@filters[:kind] || ""}
        />
      </.form>

      <section class="admin-table-region rounded-lg border border-base-300 bg-base-100">
        <table class="table table-sm">
          <thead>
            <tr>
              <th>Name</th>
              <th>Public ID</th>
              <th>Status</th>
              <th>Kind</th>
              <th>Tenants</th>
              <th>Origins</th>
              <th>Inserted</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @rows}>
              <td>{row.organization.name}</td>
              <td class="font-mono text-xs">{row.organization.public_id}</td>
              <td><.badge value={row.organization.status} /></td>
              <td>{row.organization.kind}</td>
              <td>{row.tenant_count}</td>
              <td>{row.origin_count}</td>
              <td>{format_datetime(row.organization.inserted_at)}</td>
              <td class="text-right">
                <.link
                  navigate={~p"/admin/organizations/#{row.organization.id}"}
                  class="btn btn-ghost btn-xs"
                >
                  Open
                </.link>
              </td>
            </tr>
            <tr :if={@rows == []}>
              <td colspan="8" class="text-base-content/60">
                No organizations match these filters.
              </td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end

  defp select_options(label, values), do: [{label, ""} | option_labels(values)]
  defp option_labels(values), do: Enum.map(values, &{String.capitalize(&1), &1})
end
