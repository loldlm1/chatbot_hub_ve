defmodule AgenticAssistantPlatformVeWeb.Admin.OrganizationsLive.Show do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.ExpertiseProfile
  alias AgenticAssistantPlatformVe.OrganizationWidget
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.OrganizationTenant
  alias AgenticAssistantPlatformVe.Organizations.WidgetSettings
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  @impl true
  def mount(%{"organization_id" => organization_id}, _session, socket) do
    organization = Organizations.get_organization!(organization_id)

    {:ok,
     socket
     |> assign(:page_title, organization.name)
     |> assign(:organization, organization)
     |> assign(:membership_form, membership_form())
     |> assign(:origin_form, origin_form())
     |> assign(:widget_key_form, widget_key_form())
     |> assign(:new_widget_token, nil)
     |> assign(:widget_diagnostic_form, widget_diagnostic_form(organization))
     |> assign(:widget_diagnostic_result, nil)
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

  def handle_event("update_assistant", %{"assistant" => attrs}, socket) do
    organization = socket.assigns.organization
    assistant = socket.assigns.organization_assistant

    case Assistants.update_assistant(assistant, assistant_attrs(attrs)) do
      {:ok, assistant} ->
        AdminAudit.record_socket(socket, "admin.organization_assistant.update",
          target_type: "agentic_assistant",
          target_id: assistant.id,
          metadata: %{
            organization_id: organization.id,
            assistant_public_id: assistant.public_id,
            status: assistant.status,
            role: assistant.role
          }
        )

        {:noreply,
         socket
         |> put_flash(:info, "Organization assistant saved.")
         |> load_workspace()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :assistant_form, to_form(changeset, as: :assistant))}
    end
  end

  def handle_event("update_expertise", %{"expertise" => attrs}, socket) do
    organization = socket.assigns.organization
    assistant = socket.assigns.organization_assistant
    profile = socket.assigns.organization_expertise_profile

    case Assistants.update_expertise_profile(
           assistant,
           profile,
           normalize_expertise_attrs(attrs)
         ) do
      {:ok, profile} ->
        warnings = AgenticAssistantPlatformVe.Assistants.Expertise.warnings(profile)

        AdminAudit.record_socket(socket, "admin.organization_assistant_expertise.update",
          target_type: "assistant_expertise_profile",
          target_id: profile.id,
          metadata: %{
            organization_id: organization.id,
            assistant_id: assistant.id,
            enabled: profile.enabled,
            warning_count: length(warnings)
          }
        )

        {:noreply,
         socket
         |> put_flash(:info, "Organization assistant expertise saved.")
         |> load_workspace()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :expertise_form, to_form(changeset, as: :expertise))}

      {:error, _reason} ->
        {:noreply,
         put_flash(socket, :error, "Organization assistant expertise could not be saved.")}
    end
  end

  def handle_event("add_scope_tenant", %{"scope_tenant" => attrs}, socket) do
    organization = socket.assigns.organization
    scope = socket.assigns.organization_knowledge_scope

    with {:ok, tenant_id} <- parse_id(attrs["tenant_id"]),
         {:ok, priority} <- parse_optional_integer(attrs["priority"]),
         {:ok, scope_tenant} <- Assistants.add_scope_tenant(scope, tenant_id, priority: priority) do
      AdminAudit.record_socket(socket, "admin.organization_knowledge_scope_tenant.add",
        target_type: "knowledge_scope_tenant",
        target_id: scope_tenant.id,
        metadata: %{
          organization_id: organization.id,
          knowledge_scope_public_id: scope.public_id,
          tenant_id: tenant_id,
          priority: scope_tenant.priority
        }
      )

      {:noreply,
       socket
       |> put_flash(:info, "Knowledge scope tenant saved.")
       |> assign(:scope_tenant_form, scope_tenant_form())
       |> load_workspace()}
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :scope_tenant_form, to_form(changeset, as: :scope_tenant))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Tenant could not be added to the knowledge scope.")}
    end
  end

  def handle_event("remove_scope_tenant", %{"tenant-id" => tenant_id}, socket) do
    organization = socket.assigns.organization
    scope = socket.assigns.organization_knowledge_scope

    with {:ok, tenant_id} <- parse_id(tenant_id),
         {:ok, scope_tenant} <- Assistants.remove_scope_tenant(scope, tenant_id) do
      AdminAudit.record_socket(socket, "admin.organization_knowledge_scope_tenant.remove",
        target_type: "knowledge_scope_tenant",
        target_id: scope_tenant.id,
        metadata: %{
          organization_id: organization.id,
          knowledge_scope_public_id: scope.public_id,
          tenant_id: tenant_id
        }
      )

      {:noreply,
       socket |> put_flash(:info, "Knowledge scope tenant disabled.") |> load_workspace()}
    else
      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Knowledge scope tenant was not found.")}
    end
  end

  def handle_event("update_widget_settings", %{"widget_settings" => attrs}, socket) do
    organization = socket.assigns.organization
    settings = socket.assigns.organization_widget_settings

    case OrganizationWidget.update_settings(organization, settings, attrs) do
      {:ok, settings} ->
        AdminAudit.record_socket(socket, "admin.organization_widget_settings.update",
          target_type: "organization_widget_settings",
          target_id: settings.id,
          metadata: %{
            organization_id: organization.id,
            assistant_id: settings.assistant_id,
            enabled: settings.enabled
          }
        )

        {:noreply,
         socket
         |> put_flash(:info, "Organization widget settings saved.")
         |> assign(:new_widget_token, nil)
         |> load_workspace()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:new_widget_token, nil)
         |> assign(:organization_widget_settings_form, to_form(changeset, as: :widget_settings))}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:new_widget_token, nil)
         |> put_flash(:error, "Organization widget settings could not be saved.")}
    end
  end

  def handle_event("create_widget_key", %{"widget_key" => attrs}, socket) do
    organization = socket.assigns.organization

    case OrganizationWidget.create_key(organization, attrs) do
      {:ok, %{widget_key: widget_key, raw_token: raw_token}} ->
        AdminAudit.record_socket(socket, "admin.organization_widget_key.create",
          target_type: "organization_widget_key",
          target_id: widget_key.id,
          metadata: %{
            organization_id: organization.id,
            assistant_id: widget_key.assistant_id,
            status: widget_key.status,
            scope_count: length(widget_key.scopes)
          }
        )

        {:noreply,
         socket
         |> put_flash(:info, "Organization widget token created.")
         |> assign(:new_widget_token, raw_token)
         |> assign(:widget_key_form, widget_key_form())
         |> load_workspace()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:new_widget_token, nil)
         |> assign(:widget_key_form, to_form(changeset, as: :widget_key))}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:new_widget_token, nil)
         |> put_flash(:error, "Organization widget token could not be created.")}
    end
  end

  def handle_event("rotate_widget_key", %{"id" => key_id}, socket) do
    organization = socket.assigns.organization

    with {:ok, key_id} <- parse_id(key_id),
         {:ok, %{widget_key: widget_key, raw_token: raw_token, replaced_key: replaced_key}} <-
           OrganizationWidget.rotate_key(organization, key_id) do
      AdminAudit.record_socket(socket, "admin.organization_widget_key.rotate",
        target_type: "organization_widget_key",
        target_id: widget_key.id,
        metadata: %{
          organization_id: organization.id,
          assistant_id: widget_key.assistant_id,
          replaced_key_id: replaced_key.id,
          scope_count: length(widget_key.scopes)
        }
      )

      {:noreply,
       socket
       |> put_flash(:info, "Organization widget token rotated.")
       |> assign(:new_widget_token, raw_token)
       |> load_workspace()}
    else
      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:new_widget_token, nil)
         |> put_flash(:error, "Organization widget token could not be rotated.")}
    end
  end

  def handle_event("revoke_widget_key", %{"id" => key_id}, socket) do
    organization = socket.assigns.organization

    with {:ok, key_id} <- parse_id(key_id),
         {:ok, widget_key} <- OrganizationWidget.revoke_key(organization, key_id) do
      AdminAudit.record_socket(socket, "admin.organization_widget_key.revoke",
        target_type: "organization_widget_key",
        target_id: widget_key.id,
        metadata: %{
          organization_id: organization.id,
          assistant_id: widget_key.assistant_id,
          status: widget_key.status
        }
      )

      {:noreply,
       socket
       |> put_flash(:info, "Organization widget token revoked.")
       |> assign(:new_widget_token, nil)
       |> load_workspace()}
    else
      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:new_widget_token, nil)
         |> put_flash(:error, "Organization widget token was not found.")}
    end
  end

  def handle_event("diagnose_widget", %{"widget_diagnostic" => attrs}, socket) do
    organization = socket.assigns.organization
    result = OrganizationWidget.diagnose_install(organization, attrs)

    AdminAudit.record_socket(socket, "admin.organization_widget.diagnose",
      target_type: "organization_widget_diagnostic",
      target_id: organization.id,
      metadata: %{
        organization_id: organization.id,
        status: result.status,
        check_count: length(result.checks)
      }
    )

    {:noreply,
     socket
     |> assign(:widget_diagnostic_result, result)
     |> assign(:widget_diagnostic_form, widget_diagnostic_form(organization, attrs))}
  end

  defp load_workspace(socket) do
    organization = socket.assigns.organization
    memberships = Organizations.list_memberships(organization)
    origins = Organizations.list_origins(organization)
    tenants = Tenants.list_tenants(status: "active")
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)

    scope_tenants =
      if knowledge_scope, do: Assistants.list_scope_tenants(knowledge_scope), else: []

    expertise_profile = expertise_profile(assistant)
    {widget_settings, widget_settings_form} = widget_settings_assigns(organization)
    widget_keys = OrganizationWidget.list_keys(organization)
    workspace = AdminOperations.organization_workspace(organization)

    socket
    |> assign(:memberships, memberships)
    |> assign(:origins, origins)
    |> assign(:tenant_options, tenant_options(tenants))
    |> assign(:organization_assistant, assistant)
    |> assign(:assistant_form, assistant_form(assistant))
    |> assign(:organization_expertise_profile, expertise_profile)
    |> assign(:expertise_form, expertise_form(expertise_profile))
    |> assign(:organization_knowledge_scope, knowledge_scope)
    |> assign(:scope_tenants, scope_tenants)
    |> assign(:scope_tenant_form, scope_tenant_form())
    |> assign(:scope_tenant_options, scope_tenant_options(memberships))
    |> assign(:organization_workspace, workspace)
    |> assign(:assistant_options, assistant_options(organization, widget_settings))
    |> assign(:organization_widget_settings, widget_settings)
    |> assign(:organization_widget_settings_form, widget_settings_form)
    |> assign(:organization_widget_keys, widget_keys)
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

  defp widget_key_form(attrs \\ %{}) do
    attrs
    |> Enum.into(%{"name" => "Organization widget"})
    |> to_form(as: :widget_key)
  end

  defp assistant_form(assistant) do
    assistant
    |> Assistants.change_assistant()
    |> to_form(as: :assistant)
  end

  defp expertise_profile(assistant) do
    case Assistants.get_or_create_expertise_profile(assistant) do
      {:ok, profile} -> profile
      {:error, _reason} -> %ExpertiseProfile{assistant_id: assistant.id}
    end
  end

  defp expertise_form(profile) do
    %{
      "enabled" => profile.enabled,
      "store_domain" => profile.store_domain,
      "customer_segments" => join_lines(profile.customer_segments),
      "jobs_to_be_done" => join_lines(profile.jobs_to_be_done),
      "language_guidance" => join_lines(profile.language_guidance),
      "selection_dimensions" => join_lines(profile.selection_dimensions),
      "disambiguation_policy" => join_lines(profile.disambiguation_policy),
      "niche_boundaries" => join_lines(profile.niche_boundaries),
      "operator_notes" => profile.operator_notes
    }
    |> to_form(as: :expertise)
  end

  defp scope_tenant_form(attrs \\ %{}) do
    attrs
    |> Enum.into(%{"tenant_id" => "", "priority" => 0})
    |> to_form(as: :scope_tenant)
  end

  defp widget_diagnostic_form(organization, attrs \\ %{}) do
    attrs = Map.new(attrs || %{})

    %{
      "organization_public_id" =>
        attrs["organization_public_id"] || attrs[:organization_public_id] ||
          organization.public_id,
      "origin" => attrs["origin"] || attrs[:origin] || "",
      "token" => ""
    }
    |> to_form(as: :widget_diagnostic)
  end

  defp widget_settings_assigns(organization) do
    case OrganizationWidget.get_or_create_settings(organization) do
      {:ok, %WidgetSettings{} = settings} ->
        {settings,
         settings |> OrganizationWidget.change_settings() |> to_form(as: :widget_settings)}

      {:error, _reason} ->
        settings = %WidgetSettings{organization_id: organization.id}

        {settings,
         settings |> OrganizationWidget.change_settings() |> to_form(as: :widget_settings)}
    end
  end

  defp tenant_options(tenants) do
    [{"Select tenant", ""} | Enum.map(tenants, &{"#{&1.name} (#{&1.public_id})", &1.id})]
  end

  defp assistant_options(organization, %WidgetSettings{} = settings) do
    assistants =
      Assistants.list_assistants(
        scope_type: "organization",
        organization_id: organization.id,
        status: "active"
      )

    options =
      Enum.map(assistants, fn assistant ->
        {"#{assistant.name} (#{assistant.role})", assistant.id}
      end)

    current_selected? = Enum.any?(assistants, &(&1.id == settings.assistant_id))

    cond do
      options == [] ->
        [{"No active organization assistant", ""}]

      current_selected? ->
        options

      is_integer(settings.assistant_id) ->
        [{"Current assistant", settings.assistant_id} | options]

      true ->
        options
    end
  end

  defp scope_tenant_options(memberships) do
    active_memberships = Enum.filter(memberships, &(&1.status == "active"))

    [
      {"Select tenant", ""}
      | Enum.map(active_memberships, fn membership ->
          {"#{membership.tenant.name} (#{membership.tenant.public_id})", membership.tenant_id}
        end)
    ]
  end

  defp assistant_attrs(attrs) do
    attrs
    |> Map.new()
    |> Map.take(["name", "status"])
  end

  defp normalize_expertise_attrs(attrs) do
    attrs = Map.new(attrs || %{})

    Enum.reduce(ExpertiseProfile.array_fields(), attrs, fn field, attrs ->
      key = Atom.to_string(field)
      Map.put(attrs, key, split_lines(attrs[key] || attrs[field]))
    end)
  end

  defp join_lines(values) when is_list(values), do: Enum.join(values, "\n")
  defp join_lines(_values), do: ""

  defp split_lines(value) when is_binary(value) do
    value
    |> String.split(~r/\R/, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp split_lines(values) when is_list(values), do: values
  defp split_lines(_value), do: []

  defp parse_optional_integer(value) when value in [nil, ""], do: {:ok, 0}
  defp parse_optional_integer(value), do: parse_id(value)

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
        subtitle="Organization membership, allowed origins, assistant setup, and knowledge scope"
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
            Origins authorize organization widgets only. They do not grant access to tenant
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
        This workspace stores organization membership, origin allowlists, and widget token digests.
        It does not expose integration credentials, prompts, transcripts, provider payloads, or raw
        tool data.
      </p>

      <section class="grid min-w-0 gap-4 xl:grid-cols-[minmax(0,1fr)_460px]">
        <div class="min-w-0 rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="flex flex-col gap-1">
            <h2 class="font-semibold">Organization assistant</h2>
            <p class="text-sm text-base-content/60">
              Controls the organization catalog assistant used by the private organization widget.
            </p>
          </div>

          <.form
            :let={f}
            for={@assistant_form}
            phx-submit="update_assistant"
            class="mt-4 grid gap-3 md:grid-cols-[minmax(0,1fr)_180px_auto]"
          >
            <.input field={f[:name]} label="Assistant name" />
            <.input
              field={f[:status]}
              type="select"
              label="Status"
              options={option_labels(AgenticAssistantPlatformVe.Assistants.Assistant.statuses())}
            />
            <button type="submit" class="btn btn-primary mt-6">Save assistant</button>
          </.form>

          <div class="mt-4 grid gap-3 sm:grid-cols-3">
            <div class="rounded-md border border-base-300 bg-base-200/30 p-3">
              <p class="text-xs text-base-content/60">Assistant</p>
              <p class="mt-1 font-semibold">{@organization_workspace.assistant.status}</p>
              <p class="mt-1 truncate font-mono text-xs text-base-content/55">
                {@organization_workspace.assistant.public_id}
              </p>
            </div>
            <div class="rounded-md border border-base-300 bg-base-200/30 p-3">
              <p class="text-xs text-base-content/60">Knowledge scope</p>
              <p class="mt-1 font-semibold">{@organization_workspace.knowledge_scope.status}</p>
              <p class="mt-1 truncate font-mono text-xs text-base-content/55">
                {@organization_workspace.knowledge_scope.public_id}
              </p>
            </div>
            <div class="rounded-md border border-base-300 bg-base-200/30 p-3">
              <p class="text-xs text-base-content/60">Expertise warnings</p>
              <p class="mt-1 text-2xl font-semibold">
                {@organization_workspace.assistant.expertise_warning_count}
              </p>
            </div>
          </div>

          <.form
            :let={f}
            for={@expertise_form}
            phx-submit="update_expertise"
            class="mt-5 grid gap-3"
          >
            <div class="flex flex-col gap-1">
              <h3 class="text-sm font-semibold">Bounded expertise</h3>
              <p class="text-sm text-base-content/60">
                Use this for niche language and selection policy only. Product facts stay in catalog
                and RAG.
              </p>
            </div>
            <.input field={f[:enabled]} type="checkbox" label="Use bounded expertise" />
            <.input
              field={f[:store_domain]}
              label="Domain"
              placeholder="Moda, ferreteria, farmacia..."
            />
            <div class="grid gap-3 md:grid-cols-2">
              <.input
                field={f[:customer_segments]}
                type="textarea"
                label="Customer segments"
                rows="3"
              />
              <.input
                field={f[:jobs_to_be_done]}
                type="textarea"
                label="Jobs to be done"
                rows="3"
              />
              <.input
                field={f[:language_guidance]}
                type="textarea"
                label="Language guidance"
                rows="3"
              />
              <.input
                field={f[:selection_dimensions]}
                type="textarea"
                label="Selection dimensions"
                rows="3"
              />
              <.input
                field={f[:disambiguation_policy]}
                type="textarea"
                label="Disambiguation policy"
                rows="3"
              />
              <.input
                field={f[:niche_boundaries]}
                type="textarea"
                label="Niche boundaries"
                rows="3"
              />
            </div>
            <.input field={f[:operator_notes]} type="textarea" label="Operator notes" rows="2" />
            <button type="submit" class="btn btn-primary">Save expertise</button>
          </.form>

          <div
            :if={@organization_workspace.assistant.expertise_warnings != []}
            class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3"
          >
            <p class="text-sm font-semibold text-warning">Profile warnings</p>
            <ul class="mt-2 list-disc space-y-1 pl-5 text-sm">
              <li :for={warning <- @organization_workspace.assistant.expertise_warnings}>
                {warning.message}
              </li>
            </ul>
          </div>
        </div>

        <div class="min-w-0 rounded-lg border border-base-300 bg-base-100 p-4">
          <div class="flex flex-col gap-1">
            <h2 class="font-semibold">Knowledge scope tenants</h2>
            <p class="text-sm text-base-content/60">
              Only active organization member tenants can be included in the assistant knowledge
              scope.
            </p>
          </div>

          <.form
            :let={f}
            for={@scope_tenant_form}
            phx-submit="add_scope_tenant"
            class="mt-4 grid gap-3 sm:grid-cols-[minmax(0,1fr)_110px_auto]"
          >
            <.input
              field={f[:tenant_id]}
              type="select"
              label="Tenant"
              options={@scope_tenant_options}
            />
            <.input field={f[:priority]} type="number" label="Priority" min="0" />
            <button type="submit" class="btn btn-primary mt-6">Add</button>
          </.form>

          <div class="admin-table-region mt-4">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Tenant</th>
                  <th>Status</th>
                  <th>Priority</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={scope_tenant <- @scope_tenants}>
                  <td>
                    <div class="font-medium">{scope_tenant.tenant.name}</div>
                    <div class="font-mono text-xs text-base-content/55">
                      {scope_tenant.tenant.public_id}
                    </div>
                  </td>
                  <td><.badge value={scope_tenant.status} /></td>
                  <td>{scope_tenant.priority}</td>
                  <td class="text-right">
                    <button
                      :if={scope_tenant.status == "active"}
                      type="button"
                      class="btn btn-ghost btn-xs"
                      phx-click="remove_scope_tenant"
                      phx-value-tenant-id={scope_tenant.tenant_id}
                    >
                      Disable
                    </button>
                  </td>
                </tr>
                <tr :if={@scope_tenants == []}>
                  <td colspan="4" class="text-base-content/60">
                    No tenants are included in this assistant knowledge scope.
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-1">
          <h2 class="font-semibold">Organization RAG readiness</h2>
          <p class="text-sm text-base-content/60">
            Aggregate readiness for the organization assistant knowledge scope. Raw products,
            messages, credentials, prompts, and provider payloads stay excluded.
          </p>
        </div>

        <div class="mt-4 grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
          <div class="rounded-md border border-base-300 bg-base-200/30 p-3">
            <p class="text-xs text-base-content/60">Health</p>
            <p class="mt-1 text-lg font-semibold">
              {health_label(@organization_workspace.overall_health)}
            </p>
          </div>
          <div class="rounded-md border border-base-300 bg-base-200/30 p-3">
            <p class="text-xs text-base-content/60">Active products</p>
            <p class="mt-1 text-2xl font-semibold">
              {count_value(@organization_workspace.catalog_products, "active")}
            </p>
          </div>
          <div class="rounded-md border border-base-300 bg-base-200/30 p-3">
            <p class="text-xs text-base-content/60">Ready chunks</p>
            <p class="mt-1 text-2xl font-semibold">
              {count_value(@organization_workspace.rag_chunks, "ready")}
            </p>
          </div>
          <div class="rounded-md border border-base-300 bg-base-200/30 p-3">
            <p class="text-xs text-base-content/60">Widget sessions</p>
            <p class="mt-1 text-2xl font-semibold">
              {total_count(@organization_workspace.chat_sessions)}
            </p>
          </div>
        </div>

        <div class="mt-4 grid gap-4 xl:grid-cols-[320px_minmax(0,1fr)]">
          <div class="space-y-2">
            <div
              :for={area <- @organization_workspace.areas}
              class="rounded-md border border-base-300 bg-base-200/20 p-3"
            >
              <div class="flex items-center justify-between gap-3">
                <p class="font-medium">{area.label}</p>
                <span class={health_badge_class(area.state)}>{health_label(area.state)}</span>
              </div>
              <p class="mt-1 text-sm text-base-content/60">{area.summary}</p>
            </div>
          </div>

          <div class="admin-table-region">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Tenant</th>
                  <th>Scope</th>
                  <th>Products</th>
                  <th>Ready</th>
                  <th>Failed</th>
                  <th>Latest sync</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={row <- @organization_workspace.tenant_summaries}>
                  <td>
                    <div class="font-medium">{row.tenant_name}</div>
                    <div class="font-mono text-xs text-base-content/55">{row.tenant_public_id}</div>
                  </td>
                  <td>
                    <.badge value={if row.in_knowledge_scope, do: "included", else: "not scoped"} />
                  </td>
                  <td>{row.active_product_count}</td>
                  <td>{row.ready_chunk_count}</td>
                  <td>{row.failed_chunk_count}</td>
                  <td>{row.latest_sync_status || "No sync"}</td>
                </tr>
                <tr :if={@organization_workspace.tenant_summaries == []}>
                  <td colspan="6" class="text-base-content/60">
                    No active tenants are attached to this organization.
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>

        <div class="mt-4 rounded-md border border-base-300 bg-base-200/20 p-3">
          <h3 class="text-sm font-semibold">Recent organization widget sessions</h3>
          <ul class="mt-2 divide-y divide-base-300">
            <li
              :for={session <- @organization_workspace.recent_widget_sessions}
              class="flex flex-col gap-1 py-2 first:pt-0 last:pb-0 sm:flex-row sm:items-center sm:justify-between"
            >
              <span class="font-mono text-xs">{session.public_id}</span>
              <span class="text-xs text-base-content/60">
                {session.status} · {session.origin} · {timestamp_label(session.last_seen_at)}
              </span>
            </li>
            <li
              :if={@organization_workspace.recent_widget_sessions == []}
              class="py-2 text-sm text-base-content/60"
            >
              No organization widget sessions have been recorded.
            </li>
          </ul>
        </div>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-1">
          <h2 class="font-semibold">Organization widget tokens</h2>
          <p class="text-sm text-base-content/60">
            Tokens authorize the private organization assistant widget for allowed origins.
          </p>
        </div>

        <div
          :if={@new_widget_token}
          class="mt-4 rounded-md border border-success/30 bg-success/10 p-3"
        >
          <p class="text-sm font-medium text-success">New token</p>
          <code
            class="mt-2 block overflow-x-auto rounded bg-base-200 p-2 font-mono text-xs"
            data-test-id="organization-widget-token"
          >
            {@new_widget_token}
          </code>
        </div>

        <div class="mt-4 grid gap-4 xl:grid-cols-[360px_minmax(0,1fr)]">
          <div class="space-y-4">
            <.form
              :let={f}
              for={@organization_widget_settings_form}
              phx-submit="update_widget_settings"
              class="grid gap-3"
            >
              <.input
                field={f[:assistant_id]}
                type="select"
                label="Assistant"
                options={@assistant_options}
              />
              <.input field={f[:enabled]} type="checkbox" label="Widget enabled" />
              <.input field={f[:launcher_label]} label="Launcher label" />
              <.input field={f[:primary_color]} label="Primary color" />
              <button type="submit" class="btn btn-primary">Save settings</button>
            </.form>

            <.form
              :let={f}
              for={@widget_key_form}
              phx-submit="create_widget_key"
              class="grid gap-3"
            >
              <.input field={f[:name]} label="Token name" />
              <button type="submit" class="btn btn-secondary">Create token</button>
            </.form>

            <.form
              :let={f}
              for={@widget_diagnostic_form}
              phx-submit="diagnose_widget"
              class="grid gap-3 rounded-md border border-base-300 bg-base-200/20 p-3"
            >
              <div>
                <h3 class="text-sm font-semibold">Install diagnostics</h3>
                <p class="mt-1 text-xs text-base-content/60">
                  Checks public ID, origin, token status, scope, settings, and assistant readiness.
                </p>
              </div>
              <.input field={f[:organization_public_id]} label="Organization public ID" />
              <.input field={f[:origin]} label="Origin" placeholder="https://mall.example.com" />
              <.input field={f[:token]} type="password" label="Organization widget token" />
              <button type="submit" class="btn btn-outline">Run diagnostics</button>
            </.form>
          </div>

          <div class="admin-table-region">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Name</th>
                  <th>Status</th>
                  <th>Prefix</th>
                  <th>Assistant</th>
                  <th>Last used</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={key <- @organization_widget_keys}>
                  <td>{key.name}</td>
                  <td><.badge value={key.status} /></td>
                  <td class="font-mono text-xs">{key.token_prefix}</td>
                  <td>{key.assistant && key.assistant.role}</td>
                  <td>{timestamp_label(key.last_used_at)}</td>
                  <td class="text-right">
                    <div class="join">
                      <button
                        type="button"
                        class="btn join-item btn-ghost btn-xs"
                        phx-click="rotate_widget_key"
                        phx-value-id={key.id}
                      >
                        Rotate
                      </button>
                      <button
                        :if={key.status == "active"}
                        type="button"
                        class="btn join-item btn-ghost btn-xs text-error"
                        phx-click="revoke_widget_key"
                        phx-value-id={key.id}
                      >
                        Revoke
                      </button>
                    </div>
                  </td>
                </tr>
                <tr :if={@organization_widget_keys == []}>
                  <td colspan="6" class="text-base-content/60">
                    No organization widget tokens have been created.
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>

        <div
          :if={@widget_diagnostic_result}
          class="mt-4 rounded-md border border-base-300 bg-base-200/20 p-3"
          data-test-id="organization-widget-diagnostics"
        >
          <div class="flex flex-col gap-2 sm:flex-row sm:items-center sm:justify-between">
            <div>
              <h3 class="text-sm font-semibold">Diagnostic result</h3>
              <p class="text-xs text-base-content/60">
                {@widget_diagnostic_result.organization_public_id} · {@widget_diagnostic_result.origin}
              </p>
            </div>
            <span class={diagnostic_badge_class(@widget_diagnostic_result.status)}>
              {@widget_diagnostic_result.status}
            </span>
          </div>
          <div class="mt-3 grid gap-2 md:grid-cols-2">
            <div
              :for={check <- @widget_diagnostic_result.checks}
              class="rounded border border-base-300 bg-base-100 p-3"
            >
              <div class="flex items-start justify-between gap-3">
                <p class="text-sm font-medium">{check.label}</p>
                <span class={diagnostic_badge_class(check.status)}>{check.status}</span>
              </div>
              <p class="mt-1 text-sm text-base-content/60">{check.message}</p>
            </div>
          </div>
        </div>
      </section>
    </Layouts.app>
    """
  end

  defp timestamp_label(nil), do: "Never"
  defp timestamp_label(%DateTime{} = datetime), do: Calendar.strftime(datetime, "%Y-%m-%d %H:%M")

  defp health_label(:critical), do: "Critical"
  defp health_label(:attention), do: "Needs attention"
  defp health_label(:healthy), do: "Healthy"
  defp health_label(_health), do: "Unknown"

  defp health_badge_class(:critical), do: "badge badge-error badge-sm"
  defp health_badge_class(:attention), do: "badge badge-warning badge-sm"
  defp health_badge_class(:healthy), do: "badge badge-success badge-sm"
  defp health_badge_class(_health), do: "badge badge-ghost badge-sm"

  defp diagnostic_badge_class("ok"), do: "badge badge-success badge-sm"
  defp diagnostic_badge_class("warning"), do: "badge badge-warning badge-sm"
  defp diagnostic_badge_class("error"), do: "badge badge-error badge-sm"
  defp diagnostic_badge_class(_status), do: "badge badge-ghost badge-sm"

  defp count_value(counts, key), do: Map.get(counts || %{}, key, 0)

  defp option_labels(values), do: Enum.map(values, &{String.capitalize(&1), &1})
end
