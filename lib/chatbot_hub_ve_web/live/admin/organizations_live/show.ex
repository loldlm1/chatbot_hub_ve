defmodule ChatbotHubVeWeb.Admin.OrganizationsLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.Organizations
  alias ChatbotHubVe.Organizations.OrganizationTenant
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVeWeb.AdminAudit

  @impl true
  def mount(%{"organization_id" => organization_id}, _session, socket) do
    organization = Organizations.get_organization!(organization_id)

    {:ok,
     socket
     |> assign(:page_title, organization.name)
     |> assign(:organization, organization)
     |> assign(:membership_form, membership_form())
     |> assign(:origin_form, origin_form())
     |> load_workspace()}
  end

  @impl true
  def handle_event("add_tenant", %{"membership" => attrs}, socket) do
    organization = socket.assigns.organization

    with {:ok, tenant_id} <- parse_id(attrs["tenant_id"]),
         {:ok, membership} <- Organizations.add_tenant(organization, tenant_id, attrs) do
      AdminAudit.record_socket(socket, "admin.organization_tenant.add",
        target_type: "organization_tenant",
        target_id: membership.id,
        metadata: %{
          organization_id: organization.id,
          tenant_id: tenant_id,
          relationship_type: membership.relationship_type
        }
      )

      {:noreply,
       socket
       |> put_flash(:info, "Tenant membership saved.")
       |> assign(:membership_form, membership_form())
       |> load_workspace()}
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :membership_form, to_form(changeset, as: :membership))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Tenant membership could not be saved.")}
    end
  end

  def handle_event("remove_tenant", %{"tenant-id" => tenant_id}, socket) do
    organization = socket.assigns.organization

    with {:ok, tenant_id} <- parse_id(tenant_id),
         {:ok, membership} <- Organizations.remove_tenant(organization, tenant_id) do
      AdminAudit.record_socket(socket, "admin.organization_tenant.remove",
        target_type: "organization_tenant",
        target_id: membership.id,
        metadata: %{organization_id: organization.id, tenant_id: tenant_id}
      )

      {:noreply, socket |> put_flash(:info, "Tenant membership disabled.") |> load_workspace()}
    else
      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Tenant membership was not found.")}
    end
  end

  def handle_event("add_origin", %{"origin" => attrs}, socket) do
    organization = socket.assigns.organization

    case Organizations.add_origin(organization, attrs) do
      {:ok, origin} ->
        AdminAudit.record_socket(socket, "admin.organization_origin.add",
          target_type: "organization_origin",
          target_id: origin.id,
          metadata: %{organization_id: organization.id, origin: origin.origin}
        )

        {:noreply,
         socket
         |> put_flash(:info, "Organization origin added.")
         |> assign(:origin_form, origin_form())
         |> load_workspace()}

      {:error, changeset} ->
        {:noreply, assign(socket, :origin_form, to_form(changeset, as: :origin))}
    end
  end

  def handle_event("disable_origin", %{"id" => origin_id}, socket) do
    organization = socket.assigns.organization

    with {:ok, origin_id} <- parse_id(origin_id),
         {:ok, origin} <- Organizations.disable_origin(organization, origin_id) do
      AdminAudit.record_socket(socket, "admin.organization_origin.disable",
        target_type: "organization_origin",
        target_id: origin.id,
        metadata: %{organization_id: organization.id, origin: origin.origin}
      )

      {:noreply, socket |> put_flash(:info, "Organization origin disabled.") |> load_workspace()}
    else
      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Organization origin was not found.")}
    end
  end

  defp load_workspace(socket) do
    organization = socket.assigns.organization
    memberships = Organizations.list_memberships(organization)
    origins = Organizations.list_origins(organization)
    tenants = Tenants.list_tenants(status: "active")

    socket
    |> assign(:memberships, memberships)
    |> assign(:origins, origins)
    |> assign(:tenant_options, tenant_options(tenants))
  end

  defp membership_form(attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        tenant_id: "",
        relationship_type: "member",
        display_order: 0,
        metadata: %{}
      })

    %OrganizationTenant{}
    |> OrganizationTenant.changeset(attrs)
    |> to_form(as: :membership)
  end

  defp origin_form(attrs \\ %{}) do
    attrs
    |> Map.new()
    |> Map.put_new("origin", "")
    |> to_form(as: :origin)
  end

  defp tenant_options(tenants) do
    [{"Select tenant", ""} | Enum.map(tenants, &{"#{&1.name} (#{&1.public_id})", &1.id})]
  end

  defp parse_id(value) when is_integer(value), do: {:ok, value}

  defp parse_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> {:ok, integer}
      _other -> {:error, :invalid_id}
    end
  end

  defp parse_id(_value), do: {:error, :invalid_id}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      section={:admin}
    >
      <.page_header
        title={@organization.name}
        subtitle="Organization membership, allowed origins, and future assistant scope setup"
        back={~p"/admin/organizations"}
      >
        <:metadata>
          <.badge value={@organization.status} />
          <span class="text-base-content/60">{@organization.public_id}</span>
          <span class="text-base-content/60">{String.capitalize(@organization.kind)}</span>
        </:metadata>
      </.page_header>

      <section class="grid min-w-0 gap-4 lg:grid-cols-[minmax(0,1fr)_420px]">
        <div class="min-w-0 rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="flex flex-col gap-1">
            <h2 class="font-semibold">Tenant memberships</h2>
            <p class="text-sm text-base-content/60">
              Membership decides which stores can later be added to organization assistant knowledge
              scopes. A tenant can belong to multiple organizations.
            </p>
          </div>

          <.form
            :let={f}
            for={@membership_form}
            phx-submit="add_tenant"
            class="mt-4 grid gap-3 md:grid-cols-[minmax(0,1fr)_160px_120px_auto]"
          >
            <.input field={f[:tenant_id]} type="select" label="Tenant" options={@tenant_options} />
            <.input
              field={f[:relationship_type]}
              type="select"
              label="Relationship"
              options={option_labels(OrganizationTenant.relationship_types())}
            />
            <.input field={f[:display_order]} type="number" label="Order" min="0" />
            <button type="submit" class="btn btn-primary mt-6">Save</button>
          </.form>

          <div class="admin-table-region mt-4">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Tenant</th>
                  <th>Status</th>
                  <th>Relationship</th>
                  <th>Order</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={membership <- @memberships}>
                  <td>
                    <div class="font-medium">{membership.tenant.name}</div>
                    <div class="font-mono text-xs text-base-content/55">
                      {membership.tenant.public_id}
                    </div>
                  </td>
                  <td><.badge value={membership.status} /></td>
                  <td>{membership.relationship_type}</td>
                  <td>{membership.display_order}</td>
                  <td class="text-right">
                    <button
                      :if={membership.status == "active"}
                      type="button"
                      class="btn btn-ghost btn-xs"
                      phx-click="remove_tenant"
                      phx-value-tenant-id={membership.tenant_id}
                    >
                      Disable
                    </button>
                  </td>
                </tr>
                <tr :if={@memberships == []}>
                  <td colspan="5" class="text-base-content/60">
                    No tenants are attached to this organization.
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>

        <div class="min-w-0 rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Allowed origins</h2>
          <p class="mt-1 text-sm text-base-content/60">
            Origins authorize future organization widgets only. They do not grant access to tenant
            widget APIs or integration APIs.
          </p>

          <.form
            :let={f}
            for={@origin_form}
            phx-submit="add_origin"
            class="mt-4 grid gap-3 sm:grid-cols-[minmax(0,1fr)_auto]"
          >
            <.input field={f[:origin]} label="Origin" placeholder="https://mall.example.com" />
            <button type="submit" class="btn btn-primary mt-6">Add</button>
          </.form>

          <ul class="mt-4 divide-y divide-base-300">
            <li
              :for={origin <- @origins}
              class="flex items-center justify-between gap-3 py-3 first:pt-0 last:pb-0"
            >
              <div class="min-w-0">
                <p class="truncate font-mono text-xs">{origin.origin}</p>
                <.badge value={origin.status} />
              </div>
              <button
                :if={origin.status == "active"}
                type="button"
                class="btn btn-ghost btn-xs"
                phx-click="disable_origin"
                phx-value-id={origin.id}
              >
                Disable
              </button>
            </li>
            <li :if={@origins == []} class="py-3 text-sm text-base-content/60">
              No organization origins have been configured.
            </li>
          </ul>
        </div>
      </section>

      <p class="rounded-lg border border-base-300 bg-base-100 p-4 text-xs leading-5 text-base-content/60">
        This workspace stores organization membership and origin allowlists only. It does not expose
        widget tokens, integration credentials, prompts, transcripts, provider payloads, or raw tool
        data.
      </p>
    </Layouts.app>
    """
  end

  defp option_labels(values), do: Enum.map(values, &{String.capitalize(&1), &1})
end
