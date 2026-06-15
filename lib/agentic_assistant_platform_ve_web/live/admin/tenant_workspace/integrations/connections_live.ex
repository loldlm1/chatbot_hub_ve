defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.Integrations.ConnectionsLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    {:ok,
     socket
     |> assign(:page_title, "Connections")
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:connection_form, new_form())
     |> load_connections()}
  end

  @impl true
  def handle_event("create_connection", %{"connection" => params}, socket) do
    case Ecommerce.create_connection_setting(socket.assigns.scope, connection_attrs(params)) do
      {:ok, setting} ->
        AdminAudit.record_socket(socket, "admin.connection.create",
          tenant_id: socket.assigns.tenant.id,
          target_type: "ecommerce_connection_setting",
          target_id: setting.id,
          metadata: %{
            provider: setting.provider,
            base_url: setting.base_url,
            credential_source: setting.credential_source,
            credential_status: setting.credential_status,
            source_store_id: setting.source_store_id
          }
        )

        {:noreply,
         socket
         |> put_flash(:info, "Connection created.")
         |> assign(:connection_form, new_form())
         |> load_connections()}

      {:error, changeset} ->
        {:noreply,
         assign(
           socket,
           :connection_form,
           to_form(ConnectionSetting.redact_credential_changes(changeset), as: :connection)
         )}
    end
  end

  def handle_event("save_connection", %{"id" => id, "connection" => params}, socket) do
    with %ConnectionSetting{} = setting <-
           Ecommerce.get_connection_setting(socket.assigns.scope, id) do
      case Ecommerce.update_connection_setting(
             socket.assigns.scope,
             setting,
             connection_attrs(params)
           ) do
        {:ok, setting} ->
          AdminAudit.record_socket(socket, "admin.connection.update",
            tenant_id: socket.assigns.tenant.id,
            target_type: "ecommerce_connection_setting",
            target_id: setting.id,
            metadata: %{
              provider: setting.provider,
              base_url: setting.base_url,
              status: setting.status,
              credential_source: setting.credential_source,
              credential_status: setting.credential_status,
              credential_rotated: credential_submitted?(params),
              source_store_id: setting.source_store_id
            }
          )

          {:noreply, socket |> put_flash(:info, "Connection updated.") |> load_connections()}

        {:error, changeset} ->
          changeset = ConnectionSetting.redact_credential_changes(changeset)

          {:noreply,
           put_flash(
             socket,
             :error,
             "Connection could not be updated: #{inspect(changeset.errors)}"
           )}
      end
    else
      nil ->
        {:noreply, put_flash(socket, :error, "Connection not found.")}
    end
  end

  def handle_event("disable_connection", %{"id" => id}, socket) do
    case Ecommerce.disable_connection_setting(socket.assigns.scope, id) do
      {:ok, setting} ->
        AdminAudit.record_socket(socket, "admin.connection.disable",
          tenant_id: socket.assigns.tenant.id,
          target_type: "ecommerce_connection_setting",
          target_id: setting.id,
          metadata: %{provider: setting.provider}
        )

        {:noreply, socket |> put_flash(:info, "Connection disabled.") |> load_connections()}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Connection not found.")}
    end
  end

  defp load_connections(socket) do
    assign(socket, :connections, Ecommerce.list_connection_settings(socket.assigns.scope))
  end

  defp connection_attrs(params) do
    runtime_env_var =
      params
      |> Map.get("runtime_env_var", "")
      |> String.trim()

    settings =
      if runtime_env_var == "" do
        %{}
      else
        %{"runtime_env_var" => runtime_env_var}
      end

    params
    |> Map.take([
      "name",
      "provider",
      "source_store_id",
      "base_url",
      "status",
      "auth_strategy",
      "credential_hint",
      "raw_credential",
      "bearer_token"
    ])
    |> Map.put("settings", settings)
    |> Map.put("metadata", %{})
  end

  defp credential_submitted?(params) do
    params
    |> Map.get("raw_credential", "")
    |> String.trim()
    |> then(&(&1 != ""))
  end

  defp new_form do
    to_form(
      %{
        "provider" => "custom",
        "source_store_id" => "",
        "status" => "active",
        "auth_strategy" => "bearer",
        "raw_credential" => "",
        "runtime_env_var" => ""
      },
      as: :connection,
      id: "new_connection"
    )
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
        title="E-commerce connections"
        subtitle={"#{@tenant.name} · read-only catalog, policy, and live-fact sources"}
        back={~p"/admin/tenants/#{@tenant.id}"}
      >
        <:actions>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/integrations/sync-runs"}
            class="btn btn-outline btn-sm"
          >
            Sync runs
          </.link>
        </:actions>
      </.admin_header>

      <section class="border-b border-base-300 pb-8" aria-labelledby="create-connection-title">
        <h2 id="create-connection-title" class="font-semibold">Create connection</h2>
        <.form
          :let={f}
          for={@connection_form}
          phx-submit="create_connection"
          class="mt-4 grid gap-3 md:grid-cols-3"
        >
          <.input field={f[:name]} label="Name" />
          <.input
            field={f[:provider]}
            type="select"
            label="Provider"
            options={ConnectionSetting.providers()}
          />
          <.input
            field={f[:source_store_id]}
            label="Source store ID"
            placeholder="store_abc123"
          />
          <.input field={f[:base_url]} label="Base URL" />
          <.input
            field={f[:raw_credential]}
            type="password"
            label="Bearer token"
            value=""
            autocomplete="new-password"
          />
          <.input
            field={f[:status]}
            type="select"
            label="Status"
            options={ConnectionSetting.statuses()}
          />
          <.input field={f[:credential_hint]} label="Credential hint" />
          <.input
            field={f[:runtime_env_var]}
            label="External env fallback"
            placeholder="EXTERNAL_STORE_TOKEN"
          />
          <div class="flex items-end">
            <button type="submit" class="btn btn-primary btn-sm w-full md:w-auto">
              Create connection
            </button>
          </div>
        </.form>
      </section>

      <section aria-labelledby="configured-connections-title">
        <div>
          <h2 id="configured-connections-title" class="font-semibold">
            Configured connections
          </h2>
          <p class="mt-1 text-sm text-base-content/60">
            Credentials stay server-side and are never rendered after submission.
          </p>
        </div>
        <div class="mt-4 space-y-3">
          <div
            :for={setting <- @connections}
            class="rounded-lg border border-base-300 bg-base-100 p-4"
          >
            <div class="mb-3 flex flex-wrap items-center gap-2">
              <span class={"badge #{credential_badge_class(setting)}"}>
                {credential_label(setting)}
              </span>
              <span :if={setting.credential_last_rotated_at} class="text-xs text-base-content/60">
                Rotated {format_datetime(setting.credential_last_rotated_at)}
              </span>
            </div>
            <.form
              :let={f}
              for={
                to_form(connection_form_data(setting),
                  as: :connection,
                  id: "connection_#{setting.id}"
                )
              }
              phx-submit="save_connection"
              phx-value-id={setting.id}
              class="grid gap-3 md:grid-cols-4"
            >
              <.input field={f[:name]} label="Name" />
              <.input
                field={f[:provider]}
                type="select"
                label="Provider"
                options={ConnectionSetting.providers()}
              />
              <.input
                field={f[:source_store_id]}
                label="Source store ID"
              />
              <.input field={f[:base_url]} label="Base URL" />
              <.input
                field={f[:status]}
                type="select"
                label="Status"
                options={ConnectionSetting.statuses()}
              />
              <.input
                field={f[:credential_hint]}
                label="Credential hint"
              />
              <.input
                field={f[:raw_credential]}
                type="password"
                label="Rotate bearer token"
                value=""
                autocomplete="new-password"
              />
              <.input
                field={f[:runtime_env_var]}
                label="External env fallback"
              />
              <div class="flex flex-col items-stretch gap-2 sm:flex-row sm:items-end">
                <button type="submit" class="btn btn-primary btn-sm">
                  Save
                </button>
                <button
                  :if={setting.status == "active"}
                  type="button"
                  class="btn btn-ghost btn-sm text-error"
                  phx-click="disable_connection"
                  phx-value-id={setting.id}
                >
                  Disable
                </button>
              </div>
            </.form>
            <p class="mt-2 text-xs text-base-content/60">
              Auth strategy: {setting.auth_strategy} · Inserted {format_datetime(setting.inserted_at)}
            </p>
            <p :if={setting.source_store_id} class="mt-1 text-xs text-base-content/60">
              Webhook source reference: {setting.provider}/{setting.source_store_id}
            </p>
          </div>
        </div>
        <.state_panel
          :if={@connections == []}
          kind={:empty}
          title="No e-commerce connections"
          message="Create a read-only connection before requesting catalog syncs."
        />
      </section>
    </Layouts.app>
    """
  end

  defp connection_form_data(setting) do
    %{
      "name" => setting.name,
      "provider" => setting.provider,
      "source_store_id" => setting.source_store_id || "",
      "base_url" => setting.base_url,
      "status" => setting.status,
      "auth_strategy" => setting.auth_strategy,
      "credential_hint" => setting.credential_hint,
      "raw_credential" => "",
      "runtime_env_var" => get_in(setting.settings || %{}, ["runtime_env_var"]) || ""
    }
  end

  defp credential_label(%ConnectionSetting{credential_source: "encrypted"}),
    do: "Stored credential"

  defp credential_label(%ConnectionSetting{credential_source: "runtime_env_var"}),
    do: "External env fallback"

  defp credential_label(%ConnectionSetting{}), do: "Needs credential"

  defp credential_badge_class(%ConnectionSetting{credential_status: "configured"}),
    do: "badge-success"

  defp credential_badge_class(%ConnectionSetting{}), do: "badge-warning"
end
