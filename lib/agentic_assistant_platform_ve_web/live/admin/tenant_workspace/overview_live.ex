defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.OverviewLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    {:ok,
     socket
     |> assign(:page_title, tenant.name)
     |> assign(:tenant, tenant)
     |> assign(:overview, AdminOperations.tenant_workspace(scope))}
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
      <.page_header
        title={@tenant.name}
        subtitle="Tenant health, operational readiness, and investigation entry points"
        back={~p"/admin/tenants"}
      >
        <:metadata>
          <.status
            value={@overview.overall_health}
            label={health_label(@overview.overall_health)}
          />
          <span class="text-base-content/60">{@tenant.public_id}</span>
          <span class="text-base-content/60">{String.capitalize(@tenant.tier)} tier</span>
        </:metadata>
        <:actions>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/settings"} class="btn btn-primary btn-sm">
            Open settings
          </.link>
        </:actions>
      </.page_header>

      <section
        class={["rounded-lg border p-5", health_panel_class(@overview.overall_health)]}
        aria-labelledby="tenant-health-title"
        data-tenant-overall-health={@overview.overall_health}
      >
        <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Current tenant posture
            </p>
            <h2 id="tenant-health-title" class="mt-2 text-xl font-semibold">
              {health_headline(@overview.overall_health)}
            </h2>
            <p class="mt-2 max-w-3xl text-sm leading-6 text-base-content/70">
              {health_description(@overview)}
            </p>
          </div>
          <.status
            value={@overview.overall_health}
            label={health_label(@overview.overall_health)}
          />
        </div>
      </section>

      <section aria-labelledby="workspace-navigation-title">
        <div>
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Workspace map
          </p>
          <h2 id="workspace-navigation-title" class="mt-1 text-lg font-semibold">
            Open a tenant workspace
          </h2>
          <p class="mt-1 text-sm text-base-content/65">
            Every section remains tenant-scoped. Configuration changes are isolated under Settings.
          </p>
        </div>
        <div class="mt-4 grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
          <.link
            :for={section <- @tenant_workspace.sections}
            navigate={section.href}
            class={[
              "group rounded-lg border p-4 transition",
              section.key == :overview && "border-primary/35 bg-primary/5",
              section.key != :overview &&
                "border-base-300 bg-base-100 hover:border-primary/35 hover:bg-primary/5"
            ]}
            data-workspace-destination={section.key}
          >
            <div class="flex items-start justify-between gap-3">
              <div class="flex min-w-0 items-start gap-3">
                <span class="rounded-md bg-base-200 p-2">
                  <.icon name={section.icon} class="size-5" />
                </span>
                <div class="min-w-0">
                  <h3 class="font-semibold">{section.label}</h3>
                  <p class="mt-1 text-xs leading-5 text-base-content/60">
                    {section_description(section.key)}
                  </p>
                </div>
              </div>
              <.icon
                name="hero-arrow-right"
                class="mt-1 size-4 text-base-content/45 group-hover:text-primary"
              />
            </div>
          </.link>
        </div>
      </section>

      <section aria-labelledby="readiness-title">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Readiness evidence
            </p>
            <h2 id="readiness-title" class="mt-1 text-lg font-semibold">
              Health by operational area
            </h2>
          </div>
          <p class="text-xs text-base-content/55">
            Unknown means the system does not yet have enough evidence to call an area healthy.
          </p>
        </div>

        <div class="mt-4 grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
          <article
            :for={area <- @overview.areas}
            class="rounded-lg border border-base-300 bg-base-100 p-4"
            data-health-area={area.key}
          >
            <div class="flex items-start justify-between gap-3">
              <h3 class="font-semibold">{area.label}</h3>
              <.status value={area.state} compact />
            </div>
            <p class="mt-3 text-sm leading-6 text-base-content/65">{area.summary}</p>
            <.link
              navigate={section_path(@tenant.id, area.section)}
              class="mt-3 inline-flex min-h-10 items-center gap-1 text-sm font-semibold text-primary"
            >
              Review area <.icon name="hero-arrow-right" class="size-4" />
            </.link>
          </article>
        </div>
      </section>

      <section
        class="rounded-lg border border-base-300 bg-base-100 p-4"
        aria-labelledby="recent-tenant-issues-title"
      >
        <div class="flex flex-col gap-2 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
              Bounded issue evidence
            </p>
            <h2 id="recent-tenant-issues-title" class="mt-1 font-semibold">Recent issues</h2>
          </div>
          <span class="text-xs text-base-content/55">Latest 5 stored issues</span>
        </div>

        <ul :if={@overview.recent_issues != []} class="mt-4 divide-y divide-base-300">
          <li :for={issue <- @overview.recent_issues} class="py-3 first:pt-0 last:pb-0">
            <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
              <div class="min-w-0">
                <div class="flex flex-wrap items-center gap-2">
                  <h3 class="font-semibold">{issue.title}</h3>
                  <.status value={issue.status} compact />
                </div>
                <p class="admin-technical-value mt-1 text-xs text-base-content/55">
                  {issue.detail || "No safe error category was recorded"} · {format_datetime(
                    issue.occurred_at
                  )}
                </p>
              </div>
              <.link navigate={issue_path(@tenant.id, issue)} class="btn btn-outline btn-sm">
                Investigate
              </.link>
            </div>
            <div :if={Map.get(issue, :diagnosis)} class="mt-3">
              <.diagnosis diagnosis={Map.get(issue, :diagnosis)} compact />
            </div>
          </li>
        </ul>

        <.state_panel
          :if={@overview.recent_issues == []}
          kind={:empty}
          title="No recent stored issues"
          message="No failed LLM attempts or catalog sync runs are currently available in the bounded issue window."
        />
      </section>

      <p class="rounded-lg border border-base-300 bg-base-100 p-4 text-xs leading-5 text-base-content/60">
        This overview uses aggregate status, usage, and safe identifiers only. Raw messages, prompts,
        provider bodies, API credentials, widget tokens, and integration credentials are excluded.
      </p>
    </Layouts.app>
    """
  end

  defp section_path(tenant_id, :conversations),
    do: ~p"/admin/tenants/#{tenant_id}/conversations"

  defp section_path(tenant_id, :llm_operations),
    do: ~p"/admin/tenants/#{tenant_id}/llm-operations"

  defp section_path(tenant_id, :knowledge),
    do: ~p"/admin/tenants/#{tenant_id}/knowledge/catalog"

  defp section_path(tenant_id, :integrations),
    do: ~p"/admin/tenants/#{tenant_id}/integrations/connections"

  defp section_path(tenant_id, :settings), do: ~p"/admin/tenants/#{tenant_id}/settings"
  defp section_path(tenant_id, _section), do: ~p"/admin/tenants/#{tenant_id}"

  defp issue_path(tenant_id, %{type: :native_dispatch, turn_public_id: id}) when is_binary(id),
    do: ~p"/admin/tenants/#{tenant_id}/turns/#{id}"

  defp issue_path(tenant_id, %{type: :native_dispatch}),
    do: ~p"/admin/tenants/#{tenant_id}/llm-operations"

  defp issue_path(tenant_id, %{type: :sync_run}),
    do: ~p"/admin/tenants/#{tenant_id}/integrations/sync-runs"

  defp health_label(:critical), do: "Critical"
  defp health_label(:attention), do: "Needs attention"
  defp health_label(:healthy), do: "Healthy"
  defp health_label(_health), do: "Unknown"

  defp health_headline(:critical), do: "Tenant operation is blocked or disabled"
  defp health_headline(:attention), do: "One or more operational areas need review"
  defp health_headline(:healthy), do: "All monitored tenant areas are healthy"
  defp health_headline(_health), do: "Operational readiness is not yet established"

  defp health_description(overview) do
    known = Enum.count(overview.areas, &(&1.state != :unknown))
    attention = Enum.count(overview.areas, &(&1.state in [:attention, :critical]))

    "#{known} of #{length(overview.areas)} areas have evidence; #{attention} currently require attention."
  end

  defp health_panel_class(:critical), do: "border-error/45 bg-error/10"
  defp health_panel_class(:attention), do: "border-warning/45 bg-warning/10"
  defp health_panel_class(:healthy), do: "border-success/35 bg-success/10"
  defp health_panel_class(_health), do: "border-base-300 bg-base-100"

  defp section_description(:overview), do: "Tenant readiness and recent issue summary."
  defp section_description(:conversations), do: "Find sessions by outcome, usage, and activity."

  defp section_description(:llm_operations),
    do: "Review provider, routing, and workflow evidence."

  defp section_description(:workflows),
    do: "Build, review, compare, and activate agentic workflow versions."

  defp section_description(:knowledge), do: "Inspect catalog products and RAG index health."
  defp section_description(:integrations), do: "Manage read-only commerce connections and syncs."

  defp section_description(:settings),
    do: "Edit tenant, widget, expertise, and LLM configuration."
end
