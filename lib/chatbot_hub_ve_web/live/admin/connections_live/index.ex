defmodule ChatbotHubVeWeb.Admin.ConnectionsLive.Index do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.Ecommerce.ConnectionSetting
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVeWeb.AdminAudit
  alias ChatbotHubVeWeb.AdminAuth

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
    with :ok <- ensure_mutation(socket) do
      case Ecommerce.create_connection_setting(socket.assigns.scope, connection_attrs(params)) do
        {:ok, setting} ->
          AdminAudit.record_socket(socket, "admin.connection.create",
            tenant_id: socket.assigns.tenant.id,
            target_type: "ecommerce_connection_setting",
            target_id: setting.id,
            metadata: %{provider: setting.provider, base_url: setting.base_url}
          )

          {:noreply,
           socket
           |> put_flash(:info, "Connection created.")
           |> assign(:connection_form, new_form())
           |> load_connections()}

        {:error, changeset} ->
          {:noreply, assign(socket, :connection_form, to_form(changeset, as: :connection))}
      end
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}
    end
  end

  def handle_event("save_connection", %{"id" => id, "connection" => params}, socket) do
    with :ok <- ensure_mutation(socket),
         %ConnectionSetting{} = setting <-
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
              status: setting.status
            }
          )

          {:noreply, socket |> put_flash(:info, "Connection updated.") |> load_connections()}

        {:error, changeset} ->
          {:noreply, put_flash(socket, :error, inspect(changeset.errors))}
      end
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}

      nil ->
        {:noreply, put_flash(socket, :error, "Connection not found.")}
    end
  end

  def handle_event("disable_connection", %{"id" => id}, socket) do
    with :ok <- ensure_mutation(socket) do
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
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}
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
    |> Map.take(["name", "provider", "base_url", "status", "auth_strategy", "credential_hint"])
    |> Map.put("settings", settings)
    |> Map.put("metadata", %{})
  end

  defp new_form do
    to_form(
      %{
        "provider" => "custom",
        "status" => "active",
        "auth_strategy" => "bearer",
        "runtime_env_var" => ""
      },
      as: :connection,
      id: "new_connection"
    )
  end

  defp ensure_mutation(socket) do
    if AdminAuth.can_mutate?(socket), do: :ok, else: {:error, :forbidden}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header
        title="E-commerce connections"
        subtitle={@tenant.name}
        back={~p"/admin/tenants/#{@tenant.id}"}
      />

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <h2 class="font-semibold">Create connection</h2>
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
          <.input field={f[:base_url]} label="Base URL" />
          <.input
            field={f[:status]}
            type="select"
            label="Status"
            options={ConnectionSetting.statuses()}
          />
          <.input field={f[:credential_hint]} label="Credential hint" />
          <.input
            field={f[:runtime_env_var]}
            label="Runtime token env var"
            placeholder="SPREE_STORE_TOKEN"
          />
          <div class="flex items-end">
            <button
              type="submit"
              class="btn btn-primary btn-sm"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            >
              Create
            </button>
          </div>
        </.form>
      </section>

      <section class="space-y-3">
        <div :for={setting <- @connections} class="rounded-lg border border-base-300 bg-base-100 p-4">
          <.form
            :let={f}
            for={
              to_form(connection_form_data(setting), as: :connection, id: "connection_#{setting.id}")
            }
            phx-submit="save_connection"
            phx-value-id={setting.id}
            class="grid gap-3 md:grid-cols-4"
          >
            <.input
              field={f[:name]}
              label="Name"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:provider]}
              type="select"
              label="Provider"
              options={ConnectionSetting.providers()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:base_url]}
              label="Base URL"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:status]}
              type="select"
              label="Status"
              options={ConnectionSetting.statuses()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:credential_hint]}
              label="Credential hint"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:runtime_env_var]}
              label="Runtime token env var"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <div class="flex items-end gap-2">
              <button
                :if={AdminAuth.can_mutate?(@current_operator)}
                type="submit"
                class="btn btn-primary btn-sm"
              >
                Save
              </button>
              <button
                :if={AdminAuth.can_mutate?(@current_operator) && setting.status == "active"}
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
        </div>
        <p
          :if={@connections == []}
          class="rounded-lg border border-base-300 bg-base-100 p-4 text-base-content/60"
        >
          No e-commerce connection settings for this tenant.
        </p>
      </section>
    </Layouts.app>
    """
  end

  defp connection_form_data(setting) do
    %{
      "name" => setting.name,
      "provider" => setting.provider,
      "base_url" => setting.base_url,
      "status" => setting.status,
      "auth_strategy" => setting.auth_strategy,
      "credential_hint" => setting.credential_hint,
      "runtime_env_var" => get_in(setting.settings || %{}, ["runtime_env_var"]) || ""
    }
  end
end
