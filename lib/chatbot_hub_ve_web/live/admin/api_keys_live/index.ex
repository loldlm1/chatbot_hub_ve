defmodule ChatbotHubVeWeb.Admin.ApiKeysLive.Index do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.ApiKeys
  alias ChatbotHubVe.ApiKeys.ApiKey
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVeWeb.AdminAudit
  alias ChatbotHubVeWeb.AdminAuth

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    {:ok,
     socket
     |> assign(:page_title, "API Keys")
     |> assign(:tenant, tenant)
     |> assign(:scope, scope)
     |> assign(:revealed_token, nil)
     |> assign(
       :key_form,
       to_form(%{"token_type" => "widget", "name" => "", "scopes" => ""}, as: :key)
     )
     |> load_keys()}
  end

  @impl true
  def handle_event("create_key", %{"key" => params}, socket) do
    token_type = Map.get(params, "token_type", "widget")

    with :ok <- ensure_key_mutation(socket, token_type) do
      attrs = %{
        name: Map.get(params, "name"),
        scopes: parse_scopes(Map.get(params, "scopes", "")),
        metadata: %{"created_from" => "admin"}
      }

      case ApiKeys.create_key(socket.assigns.scope, token_type, attrs) do
        {:ok, %{api_key: api_key, raw_token: raw_token}} ->
          AdminAudit.record_socket(socket, "admin.api_key.create",
            tenant_id: socket.assigns.tenant.id,
            target_type: "api_key",
            target_id: api_key.id,
            metadata: %{token_type: api_key.token_type, token_prefix: api_key.token_prefix}
          )

          {:noreply,
           socket
           |> put_flash(
             :info,
             "Token created. Copy the raw token now; it will not be shown again."
           )
           |> assign(:revealed_token, %{
             api_key_id: api_key.id,
             raw_token: raw_token,
             token_type: api_key.token_type
           })
           |> load_keys()}

        {:error, changeset} ->
          {:noreply, assign(socket, :key_form, to_form(changeset, as: :key))}
      end
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "This role cannot create that token type.")}
    end
  end

  def handle_event("revoke_key", %{"id" => id}, socket) do
    case ApiKeys.get_key(socket.assigns.scope, id) do
      %ApiKey{} = api_key ->
        with :ok <- ensure_key_mutation(socket, api_key.token_type) do
          case ApiKeys.revoke_key(socket.assigns.scope, id) do
            {:ok, revoked_key} ->
              AdminAudit.record_socket(socket, "admin.api_key.revoke",
                tenant_id: socket.assigns.tenant.id,
                target_type: "api_key",
                target_id: revoked_key.id,
                metadata: %{
                  token_type: revoked_key.token_type,
                  token_prefix: revoked_key.token_prefix
                }
              )

              {:noreply,
               socket
               |> put_flash(:info, "Token revoked.")
               |> assign(:revealed_token, nil)
               |> load_keys()}

            {:error, :not_found} ->
              {:noreply, put_flash(socket, :error, "Token not found.")}
          end
        else
          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "This role cannot revoke that token type.")}
        end

      nil ->
        {:noreply, put_flash(socket, :error, "Token not found.")}
    end
  end

  def handle_event("rotate_key", %{"id" => id}, socket) do
    case ApiKeys.get_key(socket.assigns.scope, id) do
      %ApiKey{} = api_key ->
        with :ok <- ensure_key_mutation(socket, api_key.token_type) do
          case ApiKeys.rotate_key(socket.assigns.scope, id) do
            {:ok, %{api_key: replacement, raw_token: raw_token, replaced_key: replaced_key}} ->
              AdminAudit.record_socket(socket, "admin.api_key.rotate",
                tenant_id: socket.assigns.tenant.id,
                target_type: "api_key",
                target_id: replaced_key.id,
                metadata: %{
                  replacement_id: replacement.id,
                  token_type: replacement.token_type,
                  token_prefix: replacement.token_prefix
                }
              )

              {:noreply,
               socket
               |> put_flash(:info, "Token rotated. Copy the replacement token now.")
               |> assign(:revealed_token, %{
                 api_key_id: replacement.id,
                 raw_token: raw_token,
                 token_type: replacement.token_type
               })
               |> load_keys()}

            {:error, reason} ->
              {:noreply, put_flash(socket, :error, "Could not rotate token: #{inspect(reason)}")}
          end
        else
          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "This role cannot rotate that token type.")}
        end

      nil ->
        {:noreply, put_flash(socket, :error, "Token not found.")}
    end
  end

  defp load_keys(socket) do
    assign(socket, :api_keys, ApiKeys.list_keys(socket.assigns.scope))
  end

  defp ensure_key_mutation(socket, token_type) do
    cond do
      token_type in ["integration", "admin"] and AdminAuth.owner?(socket) -> :ok
      token_type == "widget" and AdminAuth.can_mutate?(socket) -> :ok
      true -> {:error, :forbidden}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header title="API keys" subtitle={@tenant.name} back={~p"/admin/tenants/#{@tenant.id}"} />

      <div :if={@revealed_token} class="rounded-lg border border-warning bg-warning/10 p-4">
        <p class="font-semibold">One-time raw token reveal</p>
        <p class="text-sm text-base-content/70">
          Copy this now. The digest is persisted, but the raw token is not.
        </p>
        <code class="mt-3 block overflow-x-auto rounded bg-base-200 p-3 text-xs" data-role="raw-token">
          {@revealed_token.raw_token}
        </code>
        <div :if={@revealed_token.token_type == "widget"} class="mt-4">
          <p class="text-sm font-semibold">Widget install snippet</p>
          <p class="text-sm text-base-content/70">
            Place this on the storefront after the allowed origin is configured.
          </p>
          <code
            class="mt-3 block overflow-x-auto rounded bg-base-200 p-3 text-xs"
            data-role="embed-snippet"
          >
            {embed_script_snippet(@tenant.public_id, @revealed_token.raw_token)}
          </code>
        </div>
      </div>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <h2 class="font-semibold">Create token</h2>
        <.form :let={f} for={@key_form} phx-submit="create_key" class="mt-4 grid gap-3 md:grid-cols-4">
          <.input
            field={f[:token_type]}
            type="select"
            label="Type"
            options={token_type_options(@current_operator)}
          />
          <.input field={f[:name]} label="Name" placeholder="Store widget key" />
          <.input field={f[:scopes]} label="Scopes" placeholder="widget:chat" />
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

      <section class="rounded-lg border border-base-300 bg-base-100">
        <table class="table table-sm">
          <thead>
            <tr>
              <th>Name</th>
              <th>Type</th>
              <th>Prefix</th>
              <th>Scopes</th>
              <th>Status</th>
              <th>Last used</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={api_key <- @api_keys}>
              <td>{api_key.name}</td>
              <td>{api_key.token_type}</td>
              <td class="font-mono text-xs">{api_key.token_prefix}</td>
              <td class="text-xs">{Enum.join(api_key.scopes || [], ", ")}</td>
              <td><.badge value={api_key.status} /></td>
              <td>{format_datetime(api_key.last_used_at)}</td>
              <td class="space-x-1 text-right">
                <button
                  :if={api_key.status == "active"}
                  class="btn btn-ghost btn-xs"
                  phx-click="rotate_key"
                  phx-value-id={api_key.id}
                  disabled={!token_mutation_allowed?(@current_operator, api_key.token_type)}
                >
                  Rotate
                </button>
                <button
                  :if={api_key.status == "active"}
                  class="btn btn-ghost btn-xs text-error"
                  phx-click="revoke_key"
                  phx-value-id={api_key.id}
                  disabled={!token_mutation_allowed?(@current_operator, api_key.token_type)}
                >
                  Revoke
                </button>
              </td>
            </tr>
            <tr :if={@api_keys == []}>
              <td colspan="7" class="text-base-content/60">No API keys for this tenant.</td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end

  defp token_type_options(operator) do
    if AdminAuth.owner?(operator) do
      [{"Widget", "widget"}, {"Integration", "integration"}, {"Admin", "admin"}]
    else
      [{"Widget", "widget"}]
    end
  end

  defp token_mutation_allowed?(operator, type) when type in ["integration", "admin"],
    do: AdminAuth.owner?(operator)

  defp token_mutation_allowed?(operator, "widget"), do: AdminAuth.can_mutate?(operator)

  defp embed_script_snippet(tenant_public_id, token) do
    src = ChatbotHubVeWeb.Endpoint.url() <> "/widget/v1/embed.js"

    ~s(<script async src="#{src}" data-tenant-public-id="#{tenant_public_id}" data-widget-token="#{token}"></script>)
  end
end
