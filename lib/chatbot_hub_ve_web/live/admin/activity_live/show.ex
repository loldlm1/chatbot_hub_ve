defmodule ChatbotHubVeWeb.Admin.ActivityLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    {:ok,
     socket
     |> assign(:page_title, "Tenant Activity")
     |> assign(:tenant, tenant)
     |> assign(:activity, AdminOperations.activity_summary(scope))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header
        title="Activity summary"
        subtitle={@tenant.name}
        back={~p"/admin/tenants/#{@tenant.id}"}
      />

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <.stat label="Messages" value={@activity.messages} />
        <.stat label="Summaries" value={@activity.summaries} />
        <.stat label="Retrieval traces" value={@activity.retrieval_traces} />
        <.stat
          label="Estimated LLM cost"
          value={format_money_micros(@activity.estimated_cost_micros)}
        />
      </div>

      <div class="grid gap-4 lg:grid-cols-2">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Chat sessions</h2>
          <.count_table rows={@activity.sessions} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">LLM attempts</h2>
          <.count_table rows={@activity.llm_attempts} />
        </section>
      </div>

      <p class="rounded-lg border border-base-300 bg-base-100 p-4 text-sm text-base-content/70">
        Full chat transcripts and raw prompts are intentionally not rendered in this admin phase.
      </p>
    </Layouts.app>
    """
  end
end
