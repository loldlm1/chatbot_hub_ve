defmodule AgenticAssistantPlatformVeWeb.AdminComponentsTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVeWeb.AdminComponents

  defmodule Harness do
    use AgenticAssistantPlatformVeWeb, :html

    import AgenticAssistantPlatformVeWeb.AdminComponents

    def filter(assigns) do
      ~H"""
      <.filter_bar id="attempt-filters" title="Attempt filters" summary="3 active filters">
        <label for="model-filter">Model</label>
        <input id="model-filter" name="model" value="openai/test" />
        <:actions>
          <button type="button">Reset filters</button>
        </:actions>
      </.filter_bar>
      """
    end
  end

  test "status includes a text label and semantic state value" do
    html = render_component(&AdminComponents.status/1, value: "failed")

    assert html =~ ~s(data-status="failed")
    assert html =~ "Failed"
    assert html =~ ~s(aria-hidden="true")
  end

  test "metric and record list bound long technical values" do
    long_id = "attempt_" <> String.duplicate("a", 320)

    metric_html =
      render_component(&AdminComponents.metric/1,
        label: "Attempt",
        value: long_id,
        detail: "Presentation-safe identifier"
      )

    list_html =
      render_component(&AdminComponents.record_list/1,
        rows: [
          %{
            title: long_id,
            subtitle: "openrouter/" <> String.duplicate("model-", 50),
            status: "succeeded",
            metadata: [{"Route", long_id}]
          }
        ]
      )

    assert metric_html =~ "admin-technical-value"
    assert list_html =~ "admin-technical-value"
    assert list_html =~ long_id
    assert list_html =~ "Succeeded"
  end

  test "safe code viewer sanitizes secrets and gives copy actions accessible names" do
    html =
      render_component(&AdminComponents.safe_code_viewer/1,
        id: "safe-code",
        label: "Attempt metadata",
        content: %{
          "status" => "failed",
          "api_key" => "sk-private-value",
          "authorization" => "Bearer private-token"
        },
        format: :json
      )

    assert html =~ "admin-code-viewer"
    assert html =~ ~s(aria-label="Copy Attempt metadata")
    assert html =~ "[REDACTED]"
    refute html =~ "sk-private-value"
    refute html =~ "private-token"
  end

  test "evidence, diagnosis, recommendation, pagination, and state contracts render semantics" do
    evidence = render_component(&AdminComponents.evidence_level/1, level: "raw_safe")

    diagnosis =
      render_component(&AdminComponents.diagnosis/1,
        diagnosis: %{
          version: "failure_diagnosis_v1",
          rule_id: :provider_timeout,
          category: "provider_timeout",
          label: "Provider timeout",
          severity: :warning,
          recovery_state: :recovered,
          summary: "A later route completed the request.",
          evidence: ["attempt.error_type", "attempt.siblings.status"],
          next_action: %{
            title: "Review path latency",
            message: "Compare route timing before changing timeout policy."
          }
        },
        compact: true
      )

    recommendation =
      render_component(&AdminComponents.recommendation/1,
        title: "Review route latency",
        message: "Compare provider latency before changing fallback order.",
        tone: :warning
      )

    pagination =
      render_component(&AdminComponents.pagination/1,
        page: 2,
        page_size: 25,
        previous: "/admin?page=1",
        next: nil,
        label: "Attempts"
      )

    assert evidence =~ "Raw safe"
    assert diagnosis =~ "Provider timeout"
    assert diagnosis =~ "Recovery: Recovered"
    assert diagnosis =~ ~s(data-diagnosis-category="provider_timeout")
    assert diagnosis =~ ~s(data-diagnosis-recovery="recovered")
    assert diagnosis =~ ~s(data-diagnosis-compact="true")
    assert diagnosis =~ "failure_diagnosis_v1"
    assert diagnosis =~ "attempt.error_type"
    assert diagnosis =~ "attempt.siblings.status"
    assert diagnosis =~ "Advisory only"
    assert diagnosis =~ "Review path latency"
    refute diagnosis =~ "<button"
    refute diagnosis =~ " href="
    assert recommendation =~ "Review route latency"
    assert pagination =~ ~s(aria-label="Attempts pagination")
    assert pagination =~ ~s(aria-disabled="true")
  end

  test "page header, filter, timeline, and operational states expose stable semantics" do
    header =
      render_component(&AdminComponents.page_header/1,
        title: "Conversation explorer",
        subtitle: "Aggregate-only tenant conversation evidence",
        eyebrow: "Tenant operations"
      )

    filters = render_component(&Harness.filter/1, %{})

    timeline =
      render_component(&AdminComponents.timeline/1,
        items: [
          %{
            title: "Primary route failed",
            description: "A timeout was recorded.",
            status: "failed",
            timestamp: "2026-06-07 12:00 UTC"
          },
          %{
            title: "Fallback recovered",
            status: "succeeded",
            timestamp: "2026-06-07 12:01 UTC"
          }
        ]
      )

    assert header =~ "Conversation explorer"
    assert header =~ "Tenant operations"
    assert filters =~ ~s(aria-labelledby="attempt-filters-title")
    assert filters =~ ~s(for="model-filter")
    assert filters =~ "Reset filters"
    assert timeline =~ "Primary route failed"
    assert timeline =~ "Fallback recovered"

    for kind <- [:loading, :empty, :warning, :failure, :degraded] do
      state =
        render_component(&AdminComponents.state_panel/1,
          kind: kind,
          title: "#{kind} state",
          message: "Presentation-safe state details."
        )

      assert state =~ "#{kind} state"
      assert state =~ "Presentation-safe state details."
    end
  end

  test "tenant workspace navigation exposes safe identity and same-tenant sections" do
    html =
      render_component(&AdminComponents.tenant_workspace_nav/1,
        workspace: %{
          tenant_id: 42,
          name: "Tenant Workspace",
          public_id: "tenant_pub_42",
          status: "active",
          tier: "starter",
          health: %{label: "Active", value: "active", tone: :success},
          section: :knowledge,
          sections: [
            %{
              key: :overview,
              label: "Overview",
              icon: "hero-rectangle-group",
              href: "/admin/tenants/42"
            },
            %{
              key: :knowledge,
              label: "Knowledge",
              icon: "hero-circle-stack",
              href: "/admin/tenants/42/knowledge/catalog"
            }
          ]
        }
      )

    assert html =~ "Tenant Workspace"
    assert html =~ "tenant_pub_42"
    assert html =~ ~s(aria-label="Copy tenant public ID")
    assert html =~ ~s(data-tenant-root="/admin/tenants/42")
    assert html =~ ~s(value="/admin/tenants/42/knowledge/catalog")
    assert html =~ ~s(aria-current="page")
    refute html =~ "raw_credential"
    refute html =~ "token"
  end
end
