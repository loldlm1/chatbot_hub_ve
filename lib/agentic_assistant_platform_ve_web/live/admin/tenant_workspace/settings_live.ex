defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.SettingsLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVe.Chat.TenantExpertise
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.AssistantProfile
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Widget.Settings, as: WidgetSettings
  alias AgenticAssistantPlatformVeWeb.AdminAudit
  alias AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.OnMount, as: TenantWorkspace

  @impl true
  def mount(%{"tenant_id" => id}, _session, socket) do
    tenant = Tenants.get_tenant!(id)

    {:ok,
     socket
     |> assign(:page_title, tenant.name)
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:settings_json, safe_json(tenant.settings || %{}))
     |> assign(:tenant_form, to_form(Tenants.change_tenant(tenant)))
     |> assign(:origin_form, to_form(%{"origin" => ""}, as: :origin))
     |> assign(:widget_diagnostic_form, widget_diagnostic_form())
     |> assign(:widget_diagnostic_result, nil)
     |> load_tenant_data()}
  end

  @impl true
  def handle_event("update_tenant", %{"tenant" => attrs}, socket) do
    with {:ok, settings} <- parse_json_map(Map.get(attrs, "settings_json", "{}")) do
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
           |> assign(
             :tenant_workspace,
             TenantWorkspace.presentation(tenant, socket.assigns.tenant_workspace.section)
           )
           |> assign(:scope, Tenants.scope_for_tenant(tenant))
           |> assign(:settings_json, safe_json(tenant.settings || %{}))
           |> assign(:tenant_form, to_form(Tenants.change_tenant(tenant)))
           |> load_tenant_data()}

        {:error, changeset} ->
          {:noreply, assign(socket, :tenant_form, to_form(changeset))}
      end
    else
      {:error, _json_reason} ->
        {:noreply, put_flash(socket, :error, "Settings must be a JSON object.")}
    end
  end

  def handle_event("add_origin", %{"origin" => %{"origin" => origin}}, socket) do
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
  end

  def handle_event("disable_origin", %{"id" => id}, socket) do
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
  end

  def handle_event("update_widget_experience", %{"widget" => submitted_attrs}, socket) do
    attrs = normalize_widget_experience_attrs(submitted_attrs)

    case Widget.update_settings(socket.assigns.scope, socket.assigns.widget_settings, attrs) do
      {:ok, settings} ->
        AdminAudit.record_socket(socket, "admin.widget_experience.update",
          tenant_id: socket.assigns.tenant.id,
          target_type: "widget_settings",
          target_id: settings.id,
          metadata: %{
            enabled: settings.enabled,
            position: settings.position,
            primary_color: settings.primary_color,
            locale: settings.locale,
            tone: settings.tone,
            suggestion_count: length(settings.suggested_prompts || [])
          }
        )

        {:noreply, socket |> put_flash(:info, "Widget experience updated.") |> load_tenant_data()}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:widget_form, to_form(changeset, as: :widget))
         |> assign(:widget_prompts_text, textarea_text(submitted_attrs["suggested_prompts"]))}
    end
  end

  def handle_event("update_assistant_profile", %{"assistant_profile" => attrs}, socket) do
    attrs = normalize_assistant_profile_attrs(attrs)

    case Tenants.update_assistant_profile(
           socket.assigns.scope,
           socket.assigns.assistant_profile,
           attrs
         ) do
      {:ok, profile} ->
        profile_warnings = TenantExpertise.warnings(profile)

        AdminAudit.record_socket(socket, "admin.assistant_profile.update",
          tenant_id: socket.assigns.tenant.id,
          target_type: "tenant_assistant_profile",
          target_id: profile.id,
          metadata: %{
            enabled: profile.enabled,
            store_domain_present: present?(profile.store_domain),
            job_count: length(profile.jobs_to_be_done || []),
            selection_dimension_count: length(profile.selection_dimensions || []),
            niche_boundary_count: length(profile.niche_boundaries || []),
            warning_count: length(profile_warnings),
            warning_codes: Enum.map(profile_warnings, & &1.code)
          }
        )

        {:noreply,
         socket
         |> put_flash(:info, "Assistant expertise updated.")
         |> load_tenant_data()}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:assistant_profile_form, to_form(changeset, as: :assistant_profile))
         |> assign_profile_texts(attrs)}
    end
  end

  def handle_event("diagnose_widget", %{"diagnostic" => attrs}, socket) do
    origin = Map.get(attrs, "origin", "")
    widget_token = Map.get(attrs, "widget_token", "")

    result =
      ApiKeys.diagnose_widget_token(
        socket.assigns.tenant.public_id,
        widget_token,
        origin,
        ["widget:chat"]
      )

    AdminAudit.record_socket(socket, "admin.widget_install.diagnose",
      tenant_id: socket.assigns.tenant.id,
      target_type: "tenant",
      target_id: socket.assigns.tenant.id,
      metadata: %{
        status: result.status,
        reason: result.reason,
        origin: result.normalized_origin,
        token_type: result.token_type
      }
    )

    {:noreply,
     socket
     |> assign(:widget_diagnostic_form, widget_diagnostic_form(origin))
     |> assign(:widget_diagnostic_result, result)}
  end

  defp load_tenant_data(socket) do
    {:ok, widget_settings} = Widget.get_or_create_settings(socket.assigns.scope)
    {:ok, assistant_profile} = Tenants.get_or_create_assistant_profile(socket.assigns.scope)

    socket
    |> assign(:origins, Tenants.list_origins(socket.assigns.scope))
    |> assign(:summary, AdminOperations.tenant_summary(socket.assigns.tenant))
    |> assign(:widget_settings, widget_settings)
    |> assign(:widget_form, to_form(Widget.change_settings(widget_settings), as: :widget))
    |> assign(:widget_prompts_text, prompts_text(widget_settings.suggested_prompts || []))
    |> assign(:assistant_profile, assistant_profile)
    |> assign(:assistant_profile_warnings, TenantExpertise.warnings(assistant_profile))
    |> assign(
      :assistant_profile_form,
      to_form(Tenants.change_assistant_profile(assistant_profile), as: :assistant_profile)
    )
    |> assign_profile_texts(assistant_profile)
    |> assign(:widget_embed_snippet, embed_script_snippet(socket.assigns.tenant.public_id))
    |> assign(:widget_preview_version, System.unique_integer([:positive]))
  end

  defp normalize_widget_experience_attrs(attrs) do
    attrs
    |> Map.take([
      "enabled",
      "position",
      "primary_color",
      "launcher_label",
      "welcome_message",
      "input_placeholder",
      "suggested_prompts",
      "locale",
      "tone",
      "avatar_url"
    ])
    |> update_attr("suggested_prompts", &parse_prompts/1)
    |> update_attr("avatar_url", fn
      "" -> nil
      value -> value
    end)
  end

  defp update_attr(attrs, key, mapper) do
    if Map.has_key?(attrs, key), do: Map.update!(attrs, key, mapper), else: attrs
  end

  defp parse_prompts(value) when is_binary(value) do
    value
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp parse_prompts(value) when is_list(value), do: value
  defp parse_prompts(_value), do: []

  defp prompts_text(prompts) when is_list(prompts), do: Enum.join(prompts, "\n")
  defp prompts_text(_prompts), do: ""

  defp textarea_text(value) when is_binary(value), do: value
  defp textarea_text(value) when is_list(value), do: Enum.join(value, "\n")
  defp textarea_text(_value), do: ""

  defp normalize_assistant_profile_attrs(attrs) do
    attrs
    |> Map.take([
      "enabled",
      "store_domain",
      "customer_segments",
      "jobs_to_be_done",
      "language_guidance",
      "selection_dimensions",
      "disambiguation_policy",
      "niche_boundaries",
      "operator_notes"
    ])
    |> Map.update("customer_segments", [], &parse_lines/1)
    |> Map.update("jobs_to_be_done", [], &parse_lines/1)
    |> Map.update("language_guidance", [], &parse_lines/1)
    |> Map.update("selection_dimensions", [], &parse_lines/1)
    |> Map.update("disambiguation_policy", [], &parse_lines/1)
    |> Map.update("niche_boundaries", [], &parse_lines/1)
  end

  defp parse_lines(value) when is_binary(value) do
    value
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp parse_lines(value) when is_list(value), do: value
  defp parse_lines(_value), do: []

  defp assign_profile_texts(socket, %AssistantProfile{} = profile) do
    assign_profile_texts(socket, %{
      "customer_segments" => profile.customer_segments || [],
      "jobs_to_be_done" => profile.jobs_to_be_done || [],
      "language_guidance" => profile.language_guidance || [],
      "selection_dimensions" => profile.selection_dimensions || [],
      "disambiguation_policy" => profile.disambiguation_policy || [],
      "niche_boundaries" => profile.niche_boundaries || []
    })
  end

  defp assign_profile_texts(socket, attrs) when is_map(attrs) do
    socket
    |> assign(:assistant_customer_segments_text, lines_text(attrs["customer_segments"]))
    |> assign(:assistant_jobs_to_be_done_text, lines_text(attrs["jobs_to_be_done"]))
    |> assign(:assistant_language_guidance_text, lines_text(attrs["language_guidance"]))
    |> assign(:assistant_selection_dimensions_text, lines_text(attrs["selection_dimensions"]))
    |> assign(
      :assistant_disambiguation_policy_text,
      lines_text(attrs["disambiguation_policy"])
    )
    |> assign(:assistant_niche_boundaries_text, lines_text(attrs["niche_boundaries"]))
  end

  defp lines_text(values) when is_list(values), do: Enum.join(values, "\n")
  defp lines_text(_values), do: ""

  defp widget_position_options do
    WidgetSettings.positions()
    |> Enum.map(fn
      "bottom_right" -> {"Bottom right", "bottom_right"}
      "bottom_left" -> {"Bottom left", "bottom_left"}
    end)
  end

  defp embed_script_snippet(tenant_public_id, token \\ "YOUR_WIDGET_TOKEN") do
    src = AgenticAssistantPlatformVeWeb.Endpoint.url() <> "/widget/v1/embed.js"

    ~s(<script async src="#{src}" data-tenant-public-id="#{tenant_public_id}" data-widget-token="#{token}"></script>)
  end

  defp widget_diagnostic_form(origin \\ "") do
    to_form(%{"origin" => origin || "", "widget_token" => ""}, as: :diagnostic)
  end

  defp diagnostic_badge_class("ok"), do: "badge badge-success badge-sm"
  defp diagnostic_badge_class("error"), do: "badge badge-error badge-sm"
  defp diagnostic_badge_class(_status), do: "badge badge-neutral badge-sm"

  defp diagnostic_summary_class("valid"),
    do: "rounded-lg border border-success/30 bg-success/10 p-3 text-sm text-success-content"

  defp diagnostic_summary_class(_status),
    do: "rounded-lg border border-error/30 bg-error/10 p-3 text-sm text-error-content"

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_value), do: false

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
        title="Settings"
        subtitle={"#{@tenant.name} · tenant, widget, assistant, routing, and diagnostics"}
        back={~p"/admin/tenants/#{@tenant.id}"}
      >
        <:actions>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/settings/api-keys"}
            class="btn btn-outline btn-sm"
          >
            API keys
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/integrations/connections"}
            class="btn btn-outline btn-sm"
          >
            Connections
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/knowledge/catalog"}
            class="btn btn-outline btn-sm"
          >
            Catalog
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/knowledge/rag"}
            class="btn btn-outline btn-sm"
          >
            RAG
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/llm-operations"}
            class="btn btn-outline btn-sm"
          >
            Activity
          </.link>
        </:actions>
      </.admin_header>

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <.stat
          label="Catalog products"
          value={total_count(@summary.catalog_products)}
          href={~p"/admin/tenants/#{@tenant.id}/knowledge/catalog"}
        />
        <.stat
          label="RAG chunks"
          value={total_count(@summary.rag_chunks)}
          href={~p"/admin/tenants/#{@tenant.id}/knowledge/rag"}
        />
        <.stat
          label="API keys"
          value={total_count(@summary.api_keys)}
          href={~p"/admin/tenants/#{@tenant.id}/settings/api-keys"}
        />
        <.stat
          label="Connections"
          value={total_count(@summary.connections)}
          href={~p"/admin/tenants/#{@tenant.id}/integrations/connections"}
        />
      </div>

      <section class="border-b border-base-300 pb-8" aria-labelledby="settings-usage-title">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h2 id="settings-usage-title" class="font-semibold">Usage observations</h2>
            <p class="text-sm text-base-content/60">
              Observed from stored attempt snapshots and redacted usage metadata.
            </p>
          </div>
          <.link navigate={~p"/admin/economics"} class="btn btn-outline btn-sm">
            Open calculator
          </.link>
        </div>
        <div class="mt-4 grid gap-3 md:grid-cols-4">
          <.stat
            label="Completed messages"
            value={@summary.chat_activity.usage_economics.completed_message_count}
          />
          <.stat
            label="Mean input tokens"
            value={@summary.chat_activity.usage_economics.averages.mean_input_tokens}
          />
          <.stat
            label="Mean output tokens"
            value={@summary.chat_activity.usage_economics.averages.mean_output_tokens}
          />
          <.stat
            label="Cost / message"
            value={
              format_money_micros(
                @summary.chat_activity.usage_economics.estimated_cost_per_message_micros
              )
            }
          />
        </div>
        <div class="mt-4 grid gap-3 md:hidden">
          <article
            :for={{tier, row} <- @summary.chat_activity.usage_economics.tiers}
            class="rounded-lg border border-base-300 bg-base-100 p-3"
          >
            <div class="flex items-start justify-between gap-3">
              <h3 class="font-semibold">{tier}</h3>
              <span class="font-medium">{format_money_micros(row.monthly_price_micros)}</span>
            </div>
            <dl class="mt-3 grid grid-cols-2 gap-3 text-sm">
              <div>
                <dt class="text-xs text-base-content/55">Suggested messages</dt>
                <dd class="mt-0.5 font-medium">
                  {row.suggested_visible_message_allowance || "needs data"}
                </dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Mode</dt>
                <dd class="mt-0.5 font-medium">{row.customer_label}</dd>
              </div>
            </dl>
          </article>
        </div>
        <div class="mt-4 hidden overflow-x-auto md:block">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Tier</th>
                <th>Price</th>
                <th>Suggested total messages</th>
                <th>Mode</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={{tier, row} <- @summary.chat_activity.usage_economics.tiers}>
                <td class="font-medium">{tier}</td>
                <td>{format_money_micros(row.monthly_price_micros)}</td>
                <td>{row.suggested_visible_message_allowance || "needs data"}</td>
                <td>
                  {row.customer_label}
                  <span
                    :if={Map.get(row, :internal_fair_use_required?)}
                    class="text-base-content/60"
                  >
                    · fair-use audit
                  </span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="border-b border-base-300 pb-8" aria-labelledby="tenant-setup-flow-title">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h2 id="tenant-setup-flow-title" class="font-semibold">Tenant setup flow</h2>
            <p class="text-sm text-base-content/60">
              Follow this order to connect a storefront without exposing server credentials.
            </p>
          </div>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/integrations/sync-runs"}
            class="btn btn-outline btn-sm"
          >
            Sync runs
          </.link>
        </div>

        <div class="mt-4 grid gap-2 md:grid-cols-2 xl:grid-cols-5">
          <a href="#widget-origins" class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60">
            <p class="text-xs font-semibold uppercase text-base-content/60">1. Origins</p>
            <p class="mt-1 text-sm font-semibold">Allow storefront domains</p>
          </a>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/settings/api-keys"}
            class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">2. Widget token</p>
            <p class="mt-1 text-sm font-semibold">Copy one-time token</p>
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/integrations/connections"}
            class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">3. Connection</p>
            <p class="mt-1 text-sm font-semibold">Use runtime env var</p>
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/integrations/sync-runs"}
            class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">4. Catalog sync</p>
            <p class="mt-1 text-sm font-semibold">Import derived products</p>
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/knowledge/rag"}
            class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">5. RAG check</p>
            <p class="mt-1 text-sm font-semibold">Index and validate chunks</p>
          </.link>
        </div>
      </section>

      <div class="grid gap-4 lg:grid-cols-2">
        <section
          class="border-b border-base-300 pb-8 lg:border-b-0 lg:border-r lg:pb-0 lg:pr-6"
          aria-labelledby="tenant-settings-title"
        >
          <h2 id="tenant-settings-title" class="font-semibold">Tenant settings</h2>
          <.form :let={f} for={@tenant_form} phx-submit="update_tenant" class="mt-4 space-y-4">
            <.input
              field={f[:name]}
              label="Name"
            />
            <.input
              field={f[:status]}
              type="select"
              label="Status"
              options={Tenant.statuses()}
            />
            <.input
              field={f[:tier]}
              type="select"
              label="Tier"
              options={Tenant.tiers()}
            />
            <label class="form-control">
              <span class="label-text">Settings JSON</span>
              <textarea
                name="tenant[settings_json]"
                class="textarea textarea-bordered min-h-32 font-mono text-xs"
              >{@settings_json}</textarea>
            </label>
            <div class="flex">
              <button type="submit" class="btn btn-primary btn-sm w-full sm:w-auto">
                Save tenant
              </button>
            </div>
          </.form>
        </section>

        <section id="widget-origins" aria-labelledby="widget-origins-title">
          <h2 id="widget-origins-title" class="font-semibold">Widget origins</h2>
          <.form
            :let={f}
            for={@origin_form}
            phx-submit="add_origin"
            class="mt-4 flex flex-col gap-3 sm:flex-row sm:items-end"
          >
            <div class="min-w-0 flex-1">
              <.input
                field={f[:origin]}
                label="Origin"
                placeholder="https://store.example.com"
              />
            </div>
            <button type="submit" class="btn btn-primary w-full sm:w-auto">
              Add origin
            </button>
          </.form>

          <div :if={@origins != []} class="mt-4 grid gap-2 md:hidden">
            <article
              :for={origin <- @origins}
              class="rounded-lg border border-base-300 bg-base-100 p-3"
            >
              <p class="break-all font-mono text-xs">{origin.origin}</p>
              <div class="mt-3 flex items-center justify-between gap-3">
                <.badge value={origin.status} />
                <button
                  :if={origin.status == "active"}
                  type="button"
                  class="btn btn-ghost btn-sm text-error"
                  phx-click="disable_origin"
                  phx-value-id={origin.id}
                >
                  Disable
                </button>
              </div>
            </article>
          </div>

          <div :if={@origins != []} class="mt-4 hidden overflow-x-auto md:block">
            <table class="table table-sm">
              <tbody>
                <tr :for={origin <- @origins}>
                  <td class="font-mono text-xs">{origin.origin}</td>
                  <td><.badge value={origin.status} /></td>
                  <td class="text-right">
                    <button
                      :if={origin.status == "active"}
                      type="button"
                      class="btn btn-ghost btn-sm"
                      phx-click="disable_origin"
                      phx-value-id={origin.id}
                    >
                      Disable
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <.state_panel
            :if={@origins == []}
            kind={:empty}
            title="No widget origins"
            message="Add an HTTPS storefront origin before issuing a widget token."
          />
        </section>
      </div>

      <section
        id="widget-experience"
        class="border-b border-base-300 pb-8"
        aria-labelledby="widget-experience-title"
      >
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h2 id="widget-experience-title" class="font-semibold">Widget experience</h2>
            <p class="text-sm text-base-content/60">
              Configure the tenant storefront widget, preview it, and copy the install snippet.
            </p>
          </div>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/settings/api-keys"}
            class="btn btn-outline btn-sm"
          >
            Widget tokens
          </.link>
        </div>

        <div class="mt-4 grid gap-4 xl:grid-cols-[minmax(0,1fr)_420px]">
          <div class="min-w-0 space-y-4">
            <.form
              :let={f}
              for={@widget_form}
              phx-submit="update_widget_experience"
              class="grid min-w-0 grid-cols-1 gap-3 md:grid-cols-2"
            >
              <.input
                field={f[:enabled]}
                type="checkbox"
                label="Widget enabled"
              />
              <.input
                field={f[:position]}
                type="select"
                label="Position"
                options={widget_position_options()}
              />
              <.input
                field={f[:primary_color]}
                type="color"
                label="Primary color"
              />
              <.input
                field={f[:launcher_label]}
                label="Launcher label"
                maxlength="48"
              />
              <.input
                field={f[:welcome_message]}
                type="textarea"
                label="Welcome message"
                rows="3"
                maxlength="220"
              />
              <.input
                field={f[:input_placeholder]}
                label="Input placeholder"
                maxlength="80"
              />
              <.input
                field={f[:locale]}
                label="Locale"
                placeholder="es-VE"
                maxlength="16"
              />
              <.input
                field={f[:tone]}
                label="Tone"
                maxlength="80"
              />
              <.input
                field={f[:avatar_url]}
                type="url"
                label="Avatar URL"
                placeholder="https://cdn.example.com/avatar.png"
              />
              <label class="fieldset mb-2 md:col-span-2">
                <span class="label mb-1">Suggested prompts</span>
                <textarea
                  name="widget[suggested_prompts]"
                  class="textarea min-h-28 w-full"
                  maxlength="360"
                >{@widget_prompts_text}</textarea>
                <span class="mt-1 text-xs text-base-content/60">
                  One prompt per line, up to four prompts.
                </span>
              </label>
              <div class="flex md:col-span-2">
                <button type="submit" class="btn btn-primary btn-sm w-full sm:w-auto">
                  Save widget experience
                </button>
              </div>
            </.form>

            <div class="rounded-lg border border-base-300 bg-base-200/60 p-4">
              <div class="flex flex-col gap-2 sm:flex-row sm:items-center sm:justify-between">
                <div>
                  <h3 class="font-semibold">Install snippet</h3>
                  <p class="text-sm text-base-content/60">
                    Replace the placeholder with a one-time revealed widget token.
                  </p>
                </div>
              </div>
              <code
                class="mt-3 block overflow-x-auto rounded bg-base-100 p-3 text-xs"
                data-role="embed-snippet"
              >
                {@widget_embed_snippet}
              </code>
            </div>

            <div class="rounded-lg border border-base-300 bg-base-200/60 p-4">
              <div>
                <h3 class="font-semibold">Widget diagnostics</h3>
                <p class="text-sm text-base-content/60">
                  Validate the storefront origin and one-time revealed widget token before release.
                </p>
              </div>

              <.form
                :let={f}
                for={@widget_diagnostic_form}
                phx-submit="diagnose_widget"
                class="mt-4 grid gap-3 md:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto]"
              >
                <.input
                  field={f[:origin]}
                  type="url"
                  label="Storefront origin"
                  placeholder="https://store.example.com"
                />
                <.input
                  field={f[:widget_token]}
                  type="password"
                  label="Widget token"
                  placeholder="aapv_wgt_..."
                  autocomplete="off"
                />
                <button type="submit" class="btn btn-outline w-full md:mt-6 md:w-auto">
                  Check install
                </button>
              </.form>

              <div :if={@widget_diagnostic_result} class="mt-4 space-y-3">
                <div class={diagnostic_summary_class(@widget_diagnostic_result.status)}>
                  <p class="font-semibold">
                    {if @widget_diagnostic_result.status == "valid",
                      do: "Widget install is valid.",
                      else: "Widget install needs attention."}
                  </p>
                  <p class="mt-1 text-xs opacity-80">
                    Token prefix: {@widget_diagnostic_result.token_prefix || "unavailable"}.
                    Origin: {@widget_diagnostic_result.normalized_origin || "invalid"}.
                  </p>
                </div>

                <div class="overflow-x-auto rounded-lg border border-base-300 bg-base-100">
                  <table class="table table-sm">
                    <tbody>
                      <tr :for={check <- @widget_diagnostic_result.checks}>
                        <td class="font-medium">{check.label}</td>
                        <td>
                          <span class={diagnostic_badge_class(check.status)}>{check.status}</span>
                        </td>
                        <td class="text-base-content/70">{check.detail}</td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              </div>
            </div>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-200/60 p-4">
            <h3 class="font-semibold">Live preview</h3>
            <p class="text-sm text-base-content/60">
              Uses the same iframe shell as the storefront embed.
            </p>
            <div class="mt-4 h-[620px] overflow-hidden rounded-lg border border-base-300 bg-white">
              <iframe
                title="Widget preview"
                class="h-full w-full border-0"
                src={
                  ~p"/widget/v1/frame?tenant_public_id=#{@tenant.public_id}&preview=true&v=#{@widget_preview_version}"
                }
              >
              </iframe>
            </div>
          </div>
        </div>
      </section>

      <section
        id="assistant-expertise"
        class="border-b border-base-300 pb-8"
        aria-labelledby="assistant-expertise-title"
      >
        <div>
          <h2 id="assistant-expertise-title" class="font-semibold">Assistant expertise</h2>
          <p class="text-sm text-base-content/60">
            Add store-specific decision guidance. Global safety and grounding rules remain system-owned.
          </p>
        </div>

        <.form
          :let={f}
          for={@assistant_profile_form}
          phx-submit="update_assistant_profile"
          class="mt-4 grid min-w-0 grid-cols-1 gap-3 md:grid-cols-2"
        >
          <.input
            field={f[:enabled]}
            type="checkbox"
            label="Expertise enabled"
          />
          <.input
            field={f[:store_domain]}
            label="Store domain"
            placeholder="Ferreteria, herramientas y mejoras del hogar"
            maxlength="120"
          />
          <label class="fieldset mb-2">
            <span class="label mb-1">Customer segments</span>
            <textarea
              name="assistant_profile[customer_segments]"
              class="textarea min-h-24 w-full"
              placeholder="hogares con poca experiencia tecnica&#10;contratistas y maestros de obra&#10;personal de mantenimiento"
            >{@assistant_customer_segments_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Jobs to be done</span>
            <textarea
              name="assistant_profile[jobs_to_be_done]"
              class="textarea min-h-24 w-full"
              placeholder="reparar fugas o piezas rotas&#10;instalar, fijar, cortar, pintar o sellar&#10;elegir herramientas o consumibles compatibles"
            >{@assistant_jobs_to_be_done_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Language guidance</span>
            <textarea
              name="assistant_profile[language_guidance]"
              class="textarea min-h-24 w-full"
              placeholder="tolerar errores ortograficos y venezolanismos&#10;interpretar terminos tecnicos incompletos como datos de compatibilidad a confirmar"
            >{@assistant_language_guidance_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Selection dimensions</span>
            <textarea
              name="assistant_profile[selection_dimensions]"
              class="textarea min-h-24 w-full"
              placeholder="medida&#10;material&#10;compatibilidad&#10;uso interior/exterior&#10;frecuencia de uso"
            >{@assistant_selection_dimensions_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Disambiguation policy</span>
            <textarea
              name="assistant_profile[disambiguation_policy]"
              class="textarea min-h-24 w-full"
              placeholder="preguntar solo cuando el dato faltante cambie la recomendacion&#10;si hay alternativa segura, mostrarla con el dato que falta confirmar"
            >{@assistant_disambiguation_policy_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Niche boundaries</span>
            <textarea
              name="assistant_profile[niche_boundaries]"
              class="textarea min-h-24 w-full"
              placeholder="no inferir compatibilidad electrica, presion, carga o medida exacta sin evidencia&#10;no convertir recomendaciones en instrucciones tecnicas peligrosas"
            >{@assistant_niche_boundaries_text}</textarea>
          </label>
          <.input
            field={f[:operator_notes]}
            type="textarea"
            label="Operator notes"
            rows="4"
            maxlength="600"
          />
          <div class="rounded-lg border border-base-300 bg-base-200/60 p-3 text-sm text-base-content/70">
            Use store decision guidance here. Keep exact product names, SKUs, prices, stock,
            compatibility facts, and technical specs in catalog, RAG, or live facts.
          </div>
          <div
            :if={@assistant_profile_warnings != []}
            class="md:col-span-2 rounded-lg border border-warning/40 bg-warning/10 p-3 text-sm text-base-content/80"
          >
            <h3 class="font-semibold">Profile quality hints</h3>
            <ul class="mt-2 list-disc space-y-1 pl-5">
              <li :for={warning <- @assistant_profile_warnings}>
                {warning.message}
              </li>
            </ul>
          </div>
          <div class="flex md:col-span-2">
            <button type="submit" class="btn btn-primary btn-sm w-full sm:w-auto">
              Save expertise
            </button>
          </div>
        </.form>
      </section>
    </Layouts.app>
    """
  end
end
