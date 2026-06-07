defmodule ChatbotHubVeWeb.Admin.AnalyticsLive.Index do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.AdminOperations

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Analytics")
     |> assign(:summary, AdminOperations.dashboard_summary())}
  end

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
        title="Analytics"
        subtitle="Hub-wide aggregate signals with tenant drill-down kept inside scoped workspaces"
      />

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <.metric label="Tenants" value={total_count(@summary.tenants)} href={~p"/admin/tenants"} />
        <.metric label="LLM attempts" value={total_count(@summary.llm_attempts)} />
        <.metric label="Usage rollups" value={total_count(@summary.usage_rollups)} />
        <.metric
          label="Retention backlog"
          value={@summary.retention_backlog.expired_messages}
          detail="Expired bounded messages awaiting pruning"
        />
      </div>

      <.state_panel
        kind={:degraded}
        title="Analytics workspace established"
        message="Detailed trend, comparison, and investigation views are introduced in the analytics Sprint. This route intentionally exposes aggregate operational data only."
      />
    </Layouts.app>
    """
  end
end
