defmodule ChatbotHubVeWeb.Admin.TenantsLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.ApiKeys
  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.TenantExpertise
  alias ChatbotHubVe.Chat.Workflow
  alias ChatbotHubVe.LLM.OpenRouterCatalog
  alias ChatbotHubVe.LLM.RouteCatalog
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.AssistantProfile
  alias ChatbotHubVe.Tenants.Tenant
  alias ChatbotHubVe.Widget
  alias ChatbotHubVe.Widget.Settings, as: WidgetSettings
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
     |> assign(:widget_diagnostic_form, widget_diagnostic_form())
     |> assign(:widget_diagnostic_result, nil)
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

  def handle_event("update_widget_experience", %{"widget" => submitted_attrs}, socket) do
    with :ok <- ensure_mutation(socket) do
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

          {:noreply,
           socket |> put_flash(:info, "Widget experience updated.") |> load_tenant_data()}

        {:error, changeset} ->
          {:noreply,
           socket
           |> assign(:widget_form, to_form(changeset, as: :widget))
           |> assign(:widget_prompts_text, textarea_text(submitted_attrs["suggested_prompts"]))}
      end
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}
    end
  end

  def handle_event("update_llm_routing", %{"widget" => submitted_attrs}, socket) do
    with :ok <- ensure_mutation(socket) do
      attrs = normalize_llm_routing_attrs(submitted_attrs)

      case Widget.update_settings(socket.assigns.scope, socket.assigns.widget_settings, attrs) do
        {:ok, settings} ->
          AdminAudit.record_socket(socket, "admin.llm_routing.update",
            tenant_id: socket.assigns.tenant.id,
            target_type: "widget_settings",
            target_id: settings.id,
            metadata: %{
              llm_mode: settings.llm_mode,
              workflow_contract: settings.workflow_contract,
              live_llm_routes: settings.live_llm_routes,
              ordered_route_count: length(settings.live_llm_routes || []),
              openrouter_provider_strategy: settings.openrouter_provider_strategy,
              planner_reasoning_effort: settings.planner_reasoning_effort,
              final_answer_reasoning_min_effort: settings.final_answer_reasoning_min_effort,
              final_answer_reasoning_max_effort: settings.final_answer_reasoning_max_effort,
              llm_retry_budget: settings.llm_response_retry_budget,
              max_native_tool_rounds: settings.max_native_tool_rounds,
              live_llm_daily_attempt_limit: settings.live_llm_daily_attempt_limit,
              context_budget_mode: settings.prompt_budget_mode
            }
          )

          {:noreply, socket |> put_flash(:info, "LLM routing updated.") |> load_tenant_data()}

        {:error, changeset} ->
          {:noreply,
           socket
           |> assign(:widget_form, to_form(changeset, as: :widget))
           |> assign(:widget_routes_text, textarea_text(submitted_attrs["live_llm_routes"]))
           |> assign_widget_route_states(parse_routes(submitted_attrs["live_llm_routes"]))}
      end
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}
    end
  end

  def handle_event("update_assistant_profile", %{"assistant_profile" => attrs}, socket) do
    with :ok <- ensure_mutation(socket) do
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
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot mutate admin data.")}
    end
  end

  def handle_event("diagnose_widget", %{"diagnostic" => attrs}, socket) do
    with :ok <- ensure_mutation(socket) do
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
    else
      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Viewer role cannot run widget diagnostics.")}
    end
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
    |> assign(:widget_routes_text, routes_text(widget_settings.live_llm_routes || []))
    |> assign_widget_route_states(widget_settings.live_llm_routes || [])
    |> assign(:assistant_profile, assistant_profile)
    |> assign(
      :effective_prompt_preview,
      PromptBuilder.effective_prompt_preview(assistant_profile)
    )
    |> assign(
      :assistant_profile_form,
      to_form(Tenants.change_assistant_profile(assistant_profile), as: :assistant_profile)
    )
    |> assign_profile_texts(assistant_profile)
    |> assign(:assistant_runtime_summary, Workflow.summary(widget_settings.workflow_contract))
    |> assign(:effective_prompt_budget_mode, Widget.effective_prompt_budget_mode(widget_settings))
    |> assign(:widget_embed_snippet, embed_script_snippet(socket.assigns.tenant.public_id))
    |> assign(:widget_preview_version, System.unique_integer([:positive]))
  end

  defp ensure_mutation(socket) do
    if AdminAuth.can_mutate?(socket), do: :ok, else: {:error, :forbidden}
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

  defp normalize_llm_routing_attrs(attrs) do
    attrs
    |> Map.take([
      "llm_mode",
      "prompt_budget_mode",
      "planner_reasoning_effort",
      "final_answer_reasoning_min_effort",
      "final_answer_reasoning_max_effort",
      "llm_response_retry_budget",
      "max_native_tool_rounds",
      "openrouter_provider_strategy",
      "live_llm_routes",
      "live_llm_daily_attempt_limit"
    ])
    |> Map.put("workflow_contract", "planned_tool_answer")
    |> update_attr("live_llm_routes", &parse_routes/1)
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

  defp parse_routes(value) when is_binary(value) do
    value
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp parse_routes(value) when is_list(value), do: value
  defp parse_routes(_value), do: []

  defp routes_text(routes) when is_list(routes), do: Enum.join(routes, "\n")
  defp routes_text(_routes), do: ""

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

  defp preview_size(%{
         character_count: characters,
         token_estimate: tokens,
         character_budget: budget,
         truncated?: truncated?
       }) do
    suffix = if truncated?, do: " trimmed", else: ""
    "#{tokens} tokens, #{characters}/#{budget} chars#{suffix}"
  end

  defp preview_size(_size), do: "0 tokens"

  defp widget_position_options do
    WidgetSettings.positions()
    |> Enum.map(fn
      "bottom_right" -> {"Bottom right", "bottom_right"}
      "bottom_left" -> {"Bottom left", "bottom_left"}
    end)
  end

  defp widget_llm_mode_options do
    [
      {"Demo response", "fake"},
      {"Live routes", "live_openrouter"}
    ]
  end

  defp widget_prompt_budget_options do
    [{"App default (8k)", ""}] ++
      Enum.map(WidgetSettings.prompt_budget_modes(), &{&1, &1})
  end

  defp widget_reasoning_effort_options do
    Enum.map(WidgetSettings.reasoning_efforts(), &{String.capitalize(&1), &1})
  end

  defp widget_openrouter_provider_strategy_options do
    [
      {"Weighted provider order", "weighted"},
      {"No provider order", "none"}
    ]
  end

  defp widget_llm_response_retry_budget_options do
    WidgetSettings.llm_response_retry_budget_range()
    |> Enum.map(fn
      0 -> {"Manual only", 0}
      1 -> {"One retry", 1}
      value -> {"#{value} retries", value}
    end)
  end

  defp widget_max_native_tool_rounds_options do
    WidgetSettings.max_native_tool_rounds_range()
    |> Enum.map(fn
      0 -> {"Disabled", 0}
      1 -> {"One round", 1}
      value -> {"#{value} rounds", value}
    end)
  end

  defp widget_live_llm_route_options, do: RouteCatalog.options()

  defp assign_widget_route_states(socket, routes) do
    route_states =
      routes
      |> RouteCatalog.normalize_route_ids()
      |> OpenRouterCatalog.route_states()

    socket
    |> assign(:widget_route_states, route_states)
    |> assign(:widget_route_cleanup_states, Enum.reject(route_states, & &1.selectable?))
  end

  defp route_state_badge_class(%{selectable?: true}), do: "badge badge-success badge-sm"
  defp route_state_badge_class(%{status: "disabled"}), do: "badge badge-warning badge-sm"
  defp route_state_badge_class(%{status: "unknown"}), do: "badge badge-error badge-sm"
  defp route_state_badge_class(_route_state), do: "badge badge-neutral badge-sm"

  defp form_field_errors(%Phoenix.HTML.Form{source: %{errors: errors}}, field)
       when is_list(errors) do
    translate_errors(errors, field)
  end

  defp form_field_errors(_form, _field), do: []

  defp embed_script_snippet(tenant_public_id, token \\ "YOUR_WIDGET_TOKEN") do
    src = ChatbotHubVeWeb.Endpoint.url() <> "/widget/v1/embed.js"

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

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h2 class="font-semibold">Usage observations</h2>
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
        <div class="mt-4 overflow-x-auto">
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

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h2 class="font-semibold">Tenant setup flow</h2>
            <p class="text-sm text-base-content/60">
              Follow this order to connect a storefront without exposing server credentials.
            </p>
          </div>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/sync-runs"} class="btn btn-outline btn-sm">
            Sync runs
          </.link>
        </div>

        <div class="mt-4 grid gap-2 md:grid-cols-2 xl:grid-cols-5">
          <a href="#widget-origins" class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60">
            <p class="text-xs font-semibold uppercase text-base-content/60">1. Origins</p>
            <p class="mt-1 text-sm font-semibold">Allow storefront domains</p>
          </a>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/api-keys"}
            class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">2. Widget token</p>
            <p class="mt-1 text-sm font-semibold">Copy one-time token</p>
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/connections"}
            class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">3. Connection</p>
            <p class="mt-1 text-sm font-semibold">Use runtime env var</p>
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/sync-runs"}
            class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">4. Catalog sync</p>
            <p class="mt-1 text-sm font-semibold">Import derived products</p>
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/rag"}
            class="rounded-lg border border-base-300 p-3 hover:bg-base-200/60"
          >
            <p class="text-xs font-semibold uppercase text-base-content/60">5. RAG check</p>
            <p class="mt-1 text-sm font-semibold">Index and validate chunks</p>
          </.link>
        </div>
      </section>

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

        <section id="widget-origins" class="rounded-lg border border-base-300 bg-base-100 p-4">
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

      <section id="widget-experience" class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h2 class="font-semibold">Widget experience</h2>
            <p class="text-sm text-base-content/60">
              Configure the tenant storefront widget, preview it, and copy the install snippet.
            </p>
          </div>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/api-keys"} class="btn btn-outline btn-sm">
            Widget tokens
          </.link>
        </div>

        <div class="mt-4 grid gap-4 xl:grid-cols-[minmax(0,1fr)_420px]">
          <div class="space-y-4">
            <.form
              :let={f}
              for={@widget_form}
              phx-submit="update_widget_experience"
              class="grid gap-3 md:grid-cols-2"
            >
              <.input
                field={f[:enabled]}
                type="checkbox"
                label="Widget enabled"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <.input
                field={f[:position]}
                type="select"
                label="Position"
                options={widget_position_options()}
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <.input
                field={f[:primary_color]}
                type="color"
                label="Primary color"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <.input
                field={f[:launcher_label]}
                label="Launcher label"
                maxlength="48"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <.input
                field={f[:welcome_message]}
                type="textarea"
                label="Welcome message"
                rows="3"
                maxlength="220"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <.input
                field={f[:input_placeholder]}
                label="Input placeholder"
                maxlength="80"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <.input
                field={f[:locale]}
                label="Locale"
                placeholder="es-VE"
                maxlength="16"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <.input
                field={f[:tone]}
                label="Tone"
                maxlength="80"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <.input
                field={f[:avatar_url]}
                type="url"
                label="Avatar URL"
                placeholder="https://cdn.example.com/avatar.png"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              />
              <label class="fieldset mb-2 md:col-span-2">
                <span class="label mb-1">Suggested prompts</span>
                <textarea
                  name="widget[suggested_prompts]"
                  class="textarea min-h-28 w-full"
                  maxlength="360"
                  disabled={!AdminAuth.can_mutate?(@current_operator)}
                >{@widget_prompts_text}</textarea>
                <span class="mt-1 text-xs text-base-content/60">
                  One prompt per line, up to four prompts.
                </span>
              </label>
              <div :if={AdminAuth.can_mutate?(@current_operator)} class="md:col-span-2">
                <button type="submit" class="btn btn-primary btn-sm">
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
                  disabled={!AdminAuth.can_mutate?(@current_operator)}
                />
                <.input
                  field={f[:widget_token]}
                  type="password"
                  label="Widget token"
                  placeholder="chv_wgt_..."
                  autocomplete="off"
                  disabled={!AdminAuth.can_mutate?(@current_operator)}
                />
                <button
                  :if={AdminAuth.can_mutate?(@current_operator)}
                  type="submit"
                  class="btn btn-outline mt-6"
                >
                  Check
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

      <section id="llm-routing" class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h2 class="font-semibold">LLM routing</h2>
            <p class="text-sm text-base-content/60">
              Configure model route order, retry behavior, provider policy, and workflow budgets.
            </p>
          </div>
          <div class="badge badge-outline">
            {length(@widget_settings.live_llm_routes || [])} ordered routes
          </div>
        </div>

        <div class="mt-4 grid gap-4 xl:grid-cols-[minmax(0,1fr)_360px]">
          <.form
            :let={f}
            for={@widget_form}
            phx-submit="update_llm_routing"
            class="grid gap-3 md:grid-cols-2"
          >
            <.input
              field={f[:llm_mode]}
              type="select"
              label="Response mode"
              options={widget_llm_mode_options()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <div class="rounded-lg border border-base-300 bg-base-200/50 p-3">
              <p class="text-xs font-semibold uppercase text-base-content/60">Workflow</p>
              <p class="mt-1 text-sm font-medium">Planned answer</p>
            </div>
            <.input
              field={f[:prompt_budget_mode]}
              type="select"
              label="Context budget"
              options={widget_prompt_budget_options()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:live_llm_daily_attempt_limit]}
              type="number"
              label="Daily live cap"
              min="1"
              max="1000"
              step="1"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:planner_reasoning_effort]}
              type="select"
              label="Planner reasoning"
              options={widget_reasoning_effort_options()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:final_answer_reasoning_min_effort]}
              type="select"
              label="Final min reasoning"
              options={widget_reasoning_effort_options()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:final_answer_reasoning_max_effort]}
              type="select"
              label="Final max reasoning"
              options={widget_reasoning_effort_options()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:openrouter_provider_strategy]}
              type="select"
              label="OpenRouter provider policy"
              options={widget_openrouter_provider_strategy_options()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:llm_response_retry_budget]}
              type="select"
              label="LLM retry budget"
              options={widget_llm_response_retry_budget_options()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <.input
              field={f[:max_native_tool_rounds]}
              type="select"
              label="Native tool rounds"
              options={widget_max_native_tool_rounds_options()}
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            />
            <label class="fieldset mb-2 md:col-span-2">
              <% route_errors = form_field_errors(f, :live_llm_routes) %>
              <span class="label mb-1">Ordered LLM routes</span>
              <textarea
                name="widget[live_llm_routes]"
                class={[
                  "textarea min-h-28 w-full font-mono text-xs",
                  route_errors != [] && "textarea-error"
                ]}
                maxlength="800"
                disabled={!AdminAuth.can_mutate?(@current_operator)}
              >{@widget_routes_text}</textarea>
              <span class="mt-1 text-xs text-base-content/60">
                One explicit route id per line. First route is primary; later routes run only after the previous route exhausts its retry budget.
              </span>
              <div
                :if={@widget_route_cleanup_states != []}
                class="mt-3 rounded-lg border border-warning/30 bg-warning/10 p-3 text-sm"
              >
                <div class="flex gap-2">
                  <.icon name="hero-exclamation-triangle" class="mt-0.5 size-5 text-warning" />
                  <div class="min-w-0">
                    <p class="font-medium text-warning-content">
                      Some selected routes are no longer tenant-selectable.
                    </p>
                    <p class="mt-1 text-xs text-base-content/70">
                      Cleanup removes these routes; saving will reject them until they are replaced with globally admitted OpenRouter models.
                    </p>
                    <ul class="mt-2 grid gap-1">
                      <li
                        :for={route_state <- @widget_route_cleanup_states}
                        class="flex flex-wrap items-center gap-2"
                      >
                        <code class="rounded bg-base-100 px-1.5 py-0.5 text-xs">
                          {route_state.route_id}
                        </code>
                        <span class={route_state_badge_class(route_state)}>
                          {route_state.status}
                        </span>
                      </li>
                    </ul>
                  </div>
                </div>
              </div>
              <p :for={msg <- route_errors} class="mt-1.5 flex items-center gap-2 text-sm text-error">
                <.icon name="hero-exclamation-circle" class="size-5" />
                {msg}
              </p>
            </label>
            <label class="fieldset mb-2 md:col-span-2">
              <span class="label mb-1">Known route ids</span>
              <select class="select w-full font-mono text-xs" disabled>
                <option :for={{label, route_id} <- widget_live_llm_route_options()} value={route_id}>
                  {label} - {route_id}
                </option>
              </select>
              <span class="mt-1 text-xs text-base-content/60">
                Global model admission and default ordering are managed on
                <.link navigate={~p"/admin/openrouter-models"} class="link link-hover">
                  OpenRouter Models
                </.link>
                .
              </span>
            </label>
            <div :if={AdminAuth.can_mutate?(@current_operator)} class="md:col-span-2">
              <button type="submit" class="btn btn-primary btn-sm">
                Save LLM routing
              </button>
            </div>
          </.form>

          <div class="rounded-lg border border-base-300 bg-base-200/60 p-4">
            <h3 class="font-semibold">Effective assistant workflow</h3>
            <dl class="mt-3 grid gap-2 text-sm">
              <div>
                <dt class="text-base-content/60">Planner</dt>
                <dd class="font-medium">
                  {if @assistant_runtime_summary.planner, do: "Enabled", else: "Disabled"}
                </dd>
              </div>
              <div>
                <dt class="text-base-content/60">Reasoning</dt>
                <dd class="font-medium">
                  {@widget_settings.planner_reasoning_effort} planner · {@widget_settings.final_answer_reasoning_min_effort}-{@widget_settings.final_answer_reasoning_max_effort} final
                </dd>
              </div>
              <div>
                <dt class="text-base-content/60">Tools</dt>
                <dd class="font-medium">
                  {if @assistant_runtime_summary.tools, do: "Enabled", else: "Disabled"}
                </dd>
              </div>
              <div>
                <dt class="text-base-content/60">Context budget</dt>
                <dd class="font-medium">{@effective_prompt_budget_mode}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Ordered routes</dt>
                <dd class="font-medium">{length(@widget_settings.live_llm_routes || [])}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">LLM retry budget</dt>
                <dd class="font-medium">{@widget_settings.llm_response_retry_budget}</dd>
              </div>
              <div>
                <dt class="text-base-content/60">Native tool rounds</dt>
                <dd class="font-medium">{@widget_settings.max_native_tool_rounds}</dd>
              </div>
            </dl>
          </div>
        </div>
      </section>

      <section id="assistant-expertise" class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div>
          <h2 class="font-semibold">Assistant expertise</h2>
          <p class="text-sm text-base-content/60">
            Add store-specific decision guidance. Global safety and grounding rules remain system-owned.
          </p>
        </div>

        <.form
          :let={f}
          for={@assistant_profile_form}
          phx-submit="update_assistant_profile"
          class="mt-4 grid gap-3 md:grid-cols-2"
        >
          <.input
            field={f[:enabled]}
            type="checkbox"
            label="Expertise enabled"
            disabled={!AdminAuth.can_mutate?(@current_operator)}
          />
          <.input
            field={f[:store_domain]}
            label="Store domain"
            placeholder="Ferreteria, herramientas y mejoras del hogar"
            maxlength="120"
            disabled={!AdminAuth.can_mutate?(@current_operator)}
          />
          <label class="fieldset mb-2">
            <span class="label mb-1">Customer segments</span>
            <textarea
              name="assistant_profile[customer_segments]"
              class="textarea min-h-24 w-full"
              placeholder="hogares con poca experiencia tecnica&#10;contratistas y maestros de obra&#10;personal de mantenimiento"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            >{@assistant_customer_segments_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Jobs to be done</span>
            <textarea
              name="assistant_profile[jobs_to_be_done]"
              class="textarea min-h-24 w-full"
              placeholder="reparar fugas o piezas rotas&#10;instalar, fijar, cortar, pintar o sellar&#10;elegir herramientas o consumibles compatibles"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            >{@assistant_jobs_to_be_done_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Language guidance</span>
            <textarea
              name="assistant_profile[language_guidance]"
              class="textarea min-h-24 w-full"
              placeholder="tolerar errores ortograficos y venezolanismos&#10;interpretar terminos tecnicos incompletos como datos de compatibilidad a confirmar"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            >{@assistant_language_guidance_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Selection dimensions</span>
            <textarea
              name="assistant_profile[selection_dimensions]"
              class="textarea min-h-24 w-full"
              placeholder="medida&#10;material&#10;compatibilidad&#10;uso interior/exterior&#10;frecuencia de uso"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            >{@assistant_selection_dimensions_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Disambiguation policy</span>
            <textarea
              name="assistant_profile[disambiguation_policy]"
              class="textarea min-h-24 w-full"
              placeholder="preguntar solo cuando el dato faltante cambie la recomendacion&#10;si hay alternativa segura, mostrarla con el dato que falta confirmar"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            >{@assistant_disambiguation_policy_text}</textarea>
          </label>
          <label class="fieldset mb-2">
            <span class="label mb-1">Niche boundaries</span>
            <textarea
              name="assistant_profile[niche_boundaries]"
              class="textarea min-h-24 w-full"
              placeholder="no inferir compatibilidad electrica, presion, carga o medida exacta sin evidencia&#10;no convertir recomendaciones en instrucciones tecnicas peligrosas"
              disabled={!AdminAuth.can_mutate?(@current_operator)}
            >{@assistant_niche_boundaries_text}</textarea>
          </label>
          <.input
            field={f[:operator_notes]}
            type="textarea"
            label="Operator notes"
            rows="4"
            maxlength="600"
            disabled={!AdminAuth.can_mutate?(@current_operator)}
          />
          <div class="rounded-lg border border-base-300 bg-base-200/60 p-3 text-sm text-base-content/70">
            Use store decision guidance here. Keep exact product names, SKUs, prices, stock,
            compatibility facts, and technical specs in catalog, RAG, or live facts.
          </div>
          <div
            :if={@effective_prompt_preview.assistant_profile_warnings != []}
            class="md:col-span-2 rounded-lg border border-warning/40 bg-warning/10 p-3 text-sm text-base-content/80"
          >
            <h3 class="font-semibold">Profile quality hints</h3>
            <ul class="mt-2 list-disc space-y-1 pl-5">
              <li :for={warning <- @effective_prompt_preview.assistant_profile_warnings}>
                {warning.message}
              </li>
            </ul>
          </div>
          <div :if={AdminAuth.can_mutate?(@current_operator)} class="md:col-span-2">
            <button type="submit" class="btn btn-primary btn-sm">
              Save expertise
            </button>
          </div>
        </.form>
      </section>

      <section id="effective-prompt-preview" class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div>
          <h2 class="font-semibold">Effective prompt preview</h2>
          <p class="text-sm text-base-content/60">
            Stable model instructions only. Dynamic chat data stays redacted and is summarized separately.
          </p>
        </div>

        <div class="mt-4 divide-y divide-base-300 overflow-hidden rounded-lg border border-base-300">
          <details open class="bg-base-100 p-3">
            <summary class="cursor-pointer text-sm font-semibold">Compaction contract</summary>
            <pre class="mt-3 whitespace-pre-wrap break-words text-xs leading-5 text-base-content/80">{@effective_prompt_preview.compaction_contract}</pre>
          </details>

          <details open class="bg-base-100 p-3">
            <summary class="cursor-pointer text-sm font-semibold">Planner contract</summary>
            <pre class="mt-3 whitespace-pre-wrap break-words text-xs leading-5 text-base-content/80">{@effective_prompt_preview.planner_contract}</pre>
          </details>

          <details class="bg-base-100 p-3">
            <summary class="cursor-pointer text-sm font-semibold">
              Planner tenant context
              <span class="ml-2 text-xs font-normal text-base-content/60">
                {preview_size(@effective_prompt_preview.planner_tenant_context_size)}
              </span>
            </summary>
            <pre class="mt-3 whitespace-pre-wrap break-words text-xs leading-5 text-base-content/80">{@effective_prompt_preview.planner_tenant_context || "No planner tenant context while expertise is disabled or empty."}</pre>
          </details>

          <details open class="bg-base-100 p-3">
            <summary class="cursor-pointer text-sm font-semibold">Final-answer contract</summary>
            <pre class="mt-3 whitespace-pre-wrap break-words text-xs leading-5 text-base-content/80">{@effective_prompt_preview.final_answer_contract}</pre>
          </details>

          <details class="bg-base-100 p-3">
            <summary class="cursor-pointer text-sm font-semibold">
              Final-answer tenant expertise
              <span class="ml-2 text-xs font-normal text-base-content/60">
                {preview_size(@effective_prompt_preview.final_answer_tenant_expertise_size)}
              </span>
            </summary>
            <pre class="mt-3 whitespace-pre-wrap break-words text-xs leading-5 text-base-content/80">{@effective_prompt_preview.final_answer_tenant_expertise || "No tenant expertise while expertise is disabled or empty."}</pre>
          </details>

          <div class="bg-base-100 p-3">
            <h3 class="text-sm font-semibold">Dynamic turn layers</h3>
            <dl class="mt-3 grid gap-2 text-xs md:grid-cols-2">
              <div
                :for={layer <- @effective_prompt_preview.dynamic_layers}
                class="rounded-md border border-base-300 bg-base-200/40 p-2"
              >
                <dt class="font-semibold">{layer.name}</dt>
                <dd class="mt-1 text-base-content/70">{layer.description}</dd>
              </div>
            </dl>
          </div>
        </div>
      </section>
    </Layouts.app>
    """
  end
end
