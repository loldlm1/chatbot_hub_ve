defmodule AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilderLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants

  test "redirects unauthenticated tenant builder access", %{conn: conn} do
    tenant = tenant_fixture()

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(conn, ~p"/admin/tenants/#{tenant.id}/workflows")
  end

  test "renders tenant workflow builder empty state", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Builder Empty Store")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows")

    assert has_element?(view, "h1", "Agentic workflows")
    assert html =~ "Builder Empty Store"
    assert html =~ "No agentic workflows have been created for this owner"
    assert html =~ "No active workflow assignment exists"
    assert html =~ "Workflows"
  end

  test "renders tenant workflow list, versions, and active assignment without other tenants", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Builder Store")
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(scope, key: "planned_tool_answer", name: "Storefront Builder")
    version = workflow_version_fixture(scope, workflow, version_label: "Initial storefront")
    assignment_fixture(runtime_scope, version, "storefront")

    other_scope = scope_fixture(name: "Other Builder Store")
    other_workflow = workflow_fixture(other_scope, key: "other_workflow", name: "Other Workflow")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows")

    assert has_element?(view, "[data-workflow-list]")
    assert html =~ "Storefront Builder"
    assert html =~ "Initial storefront"
    assert html =~ "Active assignment"
    assert html =~ runtime_scope.assistant_public_id
    refute html =~ other_workflow.name

    html =
      render_patch(
        view,
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert html =~ version.public_id
  end

  test "renders selected version structured projection without raw payloads", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Preview Store")
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "planned_tool_answer", name: "Preview Workflow")
    version = workflow_version_fixture(scope, workflow, version_label: "Preview v1")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert html =~ "Structured preview"
    assert html =~ "Graph topology"
    assert html =~ "planner_contract"
    assert html =~ "grant.storefront_catalog_read_only"
    assert html =~ "owner_derived"
    assert html =~ "Prompt refs"
    refute html =~ "raw provider body"
    refute html =~ "tool_result"
    refute html =~ "aapv_int_"
  end

  test "renders tenant canary readiness for selected staging assignment without sensitive data",
       %{
         conn: conn
       } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Canary Readiness Store")
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow =
      workflow_fixture(runtime_scope, key: "planned_tool_answer", name: "Canary Workflow")

    version =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow, version_label: "Canary v1")

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    record_canary_turn(scope, assignment, version)

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert has_element?(view, "[data-canary-readiness]")
    assert html =~ "Canary readiness"
    assert html =~ "Assignment-backed staging canary"
    assert html =~ "static_default"
    assert html =~ "staging · assignment_canary"
    assert html =~ version.public_id
    assert html =~ assignment.public_id
    assert html =~ live_eval.public_id
    assert html =~ "passed"
    assert html =~ "1/10 turns"
    assert html =~ "hold"
    assert html =~ "insufficient_sample"
    assert html =~ "insufficient_canary_sample"
    refute html =~ "raw_prompt"
    refute html =~ "raw provider body"
    refute html =~ "token_digest"
    refute html =~ "authorization_header"
    refute html =~ "Authorization:"
    refute html =~ "provider_response"
    refute html =~ "hidden_reasoning"
  end

  test "renders tenant default readiness for selected staging assignment without sensitive data",
       %{
         conn: conn
       } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Default Readiness Store")
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow =
      workflow_fixture(runtime_scope, key: "planned_tool_answer", name: "Default Workflow")

    version =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow, version_label: "Default v1")

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    record_default_turn(scope, assignment, version)

    assert {:ok, _sealed} =
             AgenticWorkflows.record_default_readiness(runtime_scope, workflow, version)

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert has_element?(view, "[data-default-readiness]")
    assert html =~ "Default readiness"
    assert html =~ "Assignment-backed staging default"
    assert html =~ "default_ready"
    assert html =~ "staging · assignment_default"
    assert html =~ "sealed"
    assert html =~ version.public_id
    assert html =~ assignment.public_id
    assert html =~ live_eval.public_id
    assert html =~ "passed"
    assert html =~ "1/10 turns"
    assert html =~ "insufficient_default_sample"
    refute html =~ "raw_prompt"
    refute html =~ "raw provider body"
    refute html =~ "token_digest"
    refute html =~ "authorization_header"
    refute html =~ "Authorization:"
    refute html =~ "provider_response"
    refute html =~ "hidden_reasoning"
  end

  test "renders persisted mermaid source as escaped text", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Escaped Preview Store")
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "escaped_preview", name: "Escaped Preview")

    version =
      workflow_version_fixture(scope, workflow,
        mermaid_source: "flowchart TD\n  x[\"<script>alert(1)</script>\"]"
      )

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
    refute html =~ "<script>alert(1)</script>"
  end

  test "renders organization workflow list and active catalog assignment without tenant workflows",
       %{
         conn: conn
       } do
    operator = operator_fixture()
    organization = organization_fixture(name: "Builder Mall")
    runtime_scope = organization_runtime_scope_fixture(organization)

    workflow =
      organization_workflow_fixture(organization,
        key: "organization_catalog_router",
        name: "Organization Catalog Router"
      )

    version = workflow_version_fixture(organization, workflow, version_label: "Org catalog v1")
    assignment_fixture(runtime_scope, version, "organization_catalog")

    tenant_scope = scope_fixture(name: "Tenant Not In Org Builder")
    tenant_workflow = workflow_fixture(tenant_scope, name: "Tenant Workflow")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}/workflows")

    assert has_element?(view, "h1", "Agentic workflows")
    assert html =~ "Builder Mall"
    assert html =~ "Organization Catalog Router"
    assert html =~ "Org catalog v1"
    assert html =~ runtime_scope.assistant_public_id
    refute html =~ tenant_workflow.name
  end

  test "invalid workflow query params fall back inside the same owner", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "fallback_workflow", name: "Fallback Workflow")
    version = workflow_version_fixture(scope, workflow)

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows?workflow=wf_missing&version=wfv_missing")

    assert html =~ "Fallback Workflow"
    assert html =~ version.public_id
  end

  test "version diff query params render safe structured comparison", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Diff Store")
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "diff_workflow", name: "Diff Workflow")
    base = workflow_version_fixture(scope, workflow, version_label: "Base")

    compare =
      workflow_version_fixture(scope, workflow,
        version_label: "Compare",
        context_memory_policy: changed_context_policy()
      )

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}")

    html =
      render_patch(
        view,
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{compare.public_id}&base_version=#{base.public_id}&compare_version=#{compare.public_id}"
      )

    assert html =~ "Version diff"
    assert html =~ "Policies and limits"
    assert html =~ "Activation relevant"
    assert html =~ "top_k"
    refute html =~ "raw_prompt"
    refute html =~ "provider_response"
    refute html =~ "tool_result"
  end

  test "invalid version diff params fail closed with safe message", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Invalid Diff Store")
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "invalid_diff", name: "Invalid Diff")
    version = workflow_version_fixture(scope, workflow)

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}")

    html =
      render_patch(
        view,
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}&base_version=wfv_missing&compare_version=#{version.public_id}"
      )

    assert html =~ "Selected base version is unavailable for this workflow."
    refute html =~ "Workflow version comparison is unavailable."
  end

  test "tenant builder runs deterministic workflow simulation and records safe audit", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Simulation Store")
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "planned_tool_answer", name: "Simulation Workflow")
    version = runtime_safe_workflow_version_fixture(scope, workflow, version_label: "Runtime v1")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert html =~ "Simulation playground"
    assert html =~ "Fast answer"
    assert has_element?(view, "[data-workflow-simulation]")

    html =
      render_submit(view, "run_simulation", %{
        "scenario_id" => "fast_answer"
      })

    assert html =~ "Graph overlay"
    assert html =~ "edge.planner_initial.fast_response"
    assert html =~ "Trace events"
    assert has_element?(view, "[data-simulation-graph-overlay]")
    assert has_element?(view, "[data-simulation-compact-loop]")
    assert has_element?(view, "[data-simulation-trace]")
    refute html =~ "raw_prompt"
    refute html =~ "provider_response"
    refute html =~ "simulation_catalog_lookup"

    [event] = Audit.list_events(action: "admin.agentic_workflow.simulate")
    assert event.tenant_id == tenant.id
    assert event.target_id == version.public_id
    assert event.metadata["owner_scope_type"] == "tenant"
    assert event.metadata["workflow_ref"] == workflow.key
    assert event.metadata["scenario_id"] == "fast_answer"
    assert event.metadata["terminal_node_id"] == "respond"
    assert event.metadata["selected_edge_count"] > 0
    refute inspect(event.metadata) =~ "events"
    refute inspect(event.metadata) =~ "raw_prompt"
    refute inspect(event.metadata) =~ "aapv_"
  end

  test "tenant builder preserves scenario query param and clears stale simulation on version change",
       %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Scenario URL Store")
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "planned_tool_answer", name: "Scenario URL Workflow")

    version_1 =
      runtime_safe_workflow_version_fixture(scope, workflow, version_label: "Runtime v1")

    version_2 =
      runtime_safe_workflow_version_fixture(scope, workflow, version_label: "Runtime v2")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version_1.public_id}&scenario=tool_assessment_success"
      )

    assert html =~ "Tool assessment success"

    render_change(view, "select_simulation_scenario", %{
      "scenario_id" => "schema_failure"
    })

    assert_patch(
      view,
      ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version_1.public_id}&base_version=#{version_2.public_id}&compare_version=#{version_1.public_id}&scenario=schema_failure"
    )

    html =
      render_submit(view, "run_simulation", %{
        "scenario_id" => "schema_failure"
      })

    assert html =~ "schema_failure"
    assert html =~ "failed_public_safe"

    html =
      render_patch(
        view,
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version_2.public_id}&scenario=schema_failure"
      )

    refute has_element?(view, "[data-simulation-result]")
    assert html =~ "Simulation playground"
  end

  test "invalid scenario query params fall back to a safe default", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Invalid Scenario Store")
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "planned_tool_answer", name: "Invalid Scenario")
    version = runtime_safe_workflow_version_fixture(scope, workflow)

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}&scenario=raw_prompt"
      )

    assert html =~ "Fast answer"
    refute html =~ "raw_prompt"
  end

  test "tenant builder replays latest ephemeral simulation trace with safe step audit", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Replay Store")
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "planned_tool_answer", name: "Replay Workflow")
    version = runtime_safe_workflow_version_fixture(scope, workflow, version_label: "Replay v1")

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    render_submit(view, "run_simulation", %{
      "scenario_id" => "fast_answer"
    })

    html = render_click(element(view, "[data-replay-latest-simulation]"))

    assert html =~ "Trace replay step audit"
    assert html =~ "replayed_node"
    assert html =~ "planner_initial"
    assert html =~ "replayed_edge"
    assert html =~ "edge.planner_initial.fast_response"
    assert has_element?(view, "[data-simulation-step-audit]")
    refute html =~ "raw_prompt"
    refute html =~ "provider_response"
    refute html =~ "tool_result"

    [event] = Audit.list_events(action: "admin.agentic_workflow.trace_replay")
    assert event.tenant_id == tenant.id
    assert event.target_id == version.public_id
    assert event.metadata["owner_scope_type"] == "tenant"
    assert event.metadata["replay_source"] == "latest_simulation"
    assert event.metadata["result_status"] == "replayed"
    assert event.metadata["selected_edge_count"] > 0
    refute inspect(event.metadata) =~ "events"
    refute inspect(event.metadata) =~ "raw_prompt"
  end

  test "organization builder handles unavailable historical replay as safe metadata", %{
    conn: conn
  } do
    operator = operator_fixture()
    organization = organization_fixture(name: "Historical Replay Mall")

    workflow =
      organization_workflow_fixture(organization,
        key: "planned_tool_answer",
        name: "Historical Replay Workflow"
      )

    version = runtime_safe_workflow_version_fixture(organization, workflow)

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/organizations/#{organization.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    html = render_click(element(view, "[data-load-historical-replay]"))

    assert html =~ "Trace replay step audit"
    assert html =~ "historical_trace_unavailable"
    assert has_element?(view, "[data-simulation-step-audit]")
    refute html =~ "raw_prompt"
    refute html =~ "provider_response"
    refute html =~ "tool_result"

    [event] = Audit.list_events(action: "admin.agentic_workflow.trace_replay")
    assert event.tenant_id == nil
    assert event.target_id == version.public_id
    assert event.metadata["owner_scope_type"] == "organization"
    assert event.metadata["organization_id"] == organization.id
    assert event.metadata["replay_source"] == "historical_metadata"
    assert event.metadata["reason_code"] == "historical_trace_unavailable"
    refute inspect(event.metadata) =~ "tenant_ids"
    refute inspect(event.metadata) =~ "raw_prompt"
  end

  test "organization builder runs simulation with bounded allowed tenant metadata", %{
    conn: conn
  } do
    operator = operator_fixture()
    organization = organization_fixture(name: "Simulation Mall")
    member_tenant = tenant_fixture(name: "Simulation Member")
    organization_tenant_fixture(organization, member_tenant)
    runtime_scope = organization_runtime_scope_fixture(organization)
    assistant = Assistants.get_assistant!(runtime_scope.assistant_id)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, member_tenant)

    workflow =
      organization_workflow_fixture(organization,
        key: "planned_tool_answer",
        name: "Organization Simulation"
      )

    version = runtime_safe_workflow_version_fixture(organization, workflow)

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/organizations/#{organization.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    html =
      render_submit(view, "run_simulation", %{
        "scenario_id" => "fast_answer"
      })

    assert html =~ "Graph overlay"
    assert html =~ "respond"

    [event] = Audit.list_events(action: "admin.agentic_workflow.simulate")
    assert event.tenant_id == nil
    assert event.metadata["owner_scope_type"] == "organization"
    assert event.metadata["organization_id"] == organization.id
    assert event.metadata["allowed_tenant_count"] == 1
    assert event.metadata["scenario_id"] == "fast_answer"
    refute inspect(event.metadata) =~ "tenant_ids"
  end

  test "organization builder shows unsupported simulation state without tenant workflow leakage",
       %{
         conn: conn
       } do
    operator = operator_fixture()
    organization = organization_fixture(name: "Unsupported Simulation Mall")

    workflow =
      organization_workflow_fixture(organization,
        key: "organization_catalog_router",
        name: "Organization Catalog Router"
      )

    version = workflow_version_fixture(organization, workflow, version_label: "Org catalog v1")

    tenant_scope = scope_fixture(name: "Simulation Tenant Not In Org")

    tenant_workflow =
      workflow_fixture(tenant_scope,
        key: "planned_tool_answer",
        name: "Tenant Simulation Workflow"
      )

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/organizations/#{organization.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert has_element?(view, "[data-workflow-simulation]")
    assert html =~ "No deterministic simulation handler is available"
    refute html =~ tenant_workflow.name
  end

  test "tenant builder activates a valid workflow version and records safe audit", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Activation Store")
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow =
      workflow_fixture(runtime_scope, key: "planned_tool_answer", name: "Activate Workflow")

    version =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow,
        version_label: "Activation target"
      )

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert html =~ "Required deterministic eval"
    assert has_element?(view, "[data-confirm-activation][disabled]")

    html = render_click(element(view, "[data-run-required-eval]"))
    assert html =~ "Required eval passed."
    assert html =~ "6/6 passed"

    assert render_click(element(view, "[data-confirm-activation]")) =~ "Confirm activation"

    html = render_click(element(view, "[data-activate-version]"))

    assert html =~ "Active assignment"

    assert {:ok, summary} =
             AgenticWorkflows.active_assignment_summary(
               Tenants.scope_for_tenant(tenant),
               "storefront",
               "development"
             )

    assert summary.workflow_version.id == version.id

    [event] = Audit.list_events(action: "admin.agentic_workflow.activate")
    assert event.tenant_id == tenant.id
    assert event.target_type == "agentic_workflow_assignment"
    assert event.metadata["workflow_ref"] == workflow.key
    assert event.metadata["version_public_id"] == version.public_id
    assert event.metadata["assignment_surface"] == "storefront"
    assert event.metadata["eval_gate"]["gate_decision"] == "passed"
    refute inspect(event.metadata) =~ "mermaid"
    refute inspect(event.metadata) =~ "aapv_"

    [eval_event] = Audit.list_events(action: "admin.agentic_workflow.eval_run")
    assert eval_event.target_type == "agentic_workflow_eval_run"
    assert eval_event.metadata["conclusion"] == "passed"
    assert eval_event.metadata["failed_case_count"] == 0

    [gate_event] = Audit.list_events(action: "admin.agentic_workflow.eval_gate")
    assert gate_event.target_type == "agentic_workflow_gate_decision"
    assert gate_event.metadata["decision"] == "passed"
    refute inspect(gate_event.metadata) =~ "report_json"
  end

  test "organization builder activates a valid catalog workflow version", %{conn: conn} do
    operator = operator_fixture()
    organization = organization_fixture(name: "Activation Mall")
    member_tenant = tenant_fixture(name: "Activation Member")
    organization_tenant_fixture(organization, member_tenant)
    runtime_scope = organization_runtime_scope_fixture(organization)

    workflow =
      organization_workflow_fixture(organization,
        key: "planned_tool_answer",
        name: "Organization Activation"
      )

    version =
      runtime_safe_workflow_version_fixture(organization, workflow,
        version_label: "Org activation"
      )

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/organizations/#{organization.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert render_click(element(view, "[data-run-required-eval]")) =~ "Required eval passed."
    assert render_click(element(view, "[data-confirm-activation]")) =~ "Confirm activation"
    html = render_click(element(view, "[data-activate-version]"))

    assert html =~ "Active assignment"

    assert {:ok, summary} =
             AgenticWorkflows.active_assignment_summary(
               organization,
               "organization_catalog",
               "development"
             )

    assert summary.workflow_version.id == version.id
    assert summary.assistant.id == runtime_scope.assistant_id

    [event] = Audit.list_events(action: "admin.agentic_workflow.activate")
    assert event.tenant_id == nil
    assert event.metadata["owner_scope_type"] == "organization"
    assert event.metadata["organization_id"] == organization.id
    assert event.metadata["assignment_surface"] == "organization_catalog"
    assert event.metadata["eval_gate"]["gate_decision"] == "passed"
  end

  test "tenant builder rolls back to a prior valid version and records safe audit", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Rollback Store")
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow =
      workflow_fixture(runtime_scope, key: "rollback_workflow", name: "Rollback Workflow")

    version_1 = workflow_version_fixture(runtime_scope, workflow, version_label: "v1")
    version_2 = workflow_version_fixture(runtime_scope, workflow, version_label: "v2")

    assignment_fixture(runtime_scope, version_1, "storefront")
    assignment_fixture(runtime_scope, version_2, "storefront")

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version_1.public_id}"
      )

    assert render_click(element(view, "[data-confirm-rollback]")) =~ "Confirm rollback"
    html = render_click(element(view, "[data-rollback-version]"))

    assert html =~ "Workflow version assignment rolled back."

    assert {:ok, summary} =
             AgenticWorkflows.active_assignment_summary(
               Tenants.scope_for_tenant(tenant),
               "storefront",
               "development"
             )

    assert summary.workflow_version.id == version_1.id

    [event] = Audit.list_events(action: "admin.agentic_workflow.rollback")
    assert event.tenant_id == tenant.id
    assert event.metadata["version_public_id"] == version_1.public_id
    assert event.metadata["assignment_surface"] == "storefront"
  end

  test "invalid workflow versions are blocked from assignment actions", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Invalid Assignment Store")
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow =
      workflow_fixture(runtime_scope, key: "invalid_assignment", name: "Invalid Assignment")

    invalid = workflow_version_fixture(runtime_scope, workflow, validation_status: "invalid")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{invalid.public_id}"
      )

    assert html =~ "Only valid workflow versions can be activated or used as rollback targets."
    assert has_element?(view, "[data-confirm-activation][disabled]")
    assert has_element?(view, "[data-confirm-rollback][disabled]")
  end

  test "tenant builder shows failed and stale gate states as blocking", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Blocked Gate Store")
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer", name: "Blocked Gate")
    failed_version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)
    stale_version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    eval_run_fixture(runtime_scope, workflow, failed_version,
      conclusion: "failed",
      passed_case_count: 5,
      failed_case_count: 1,
      report_json: %{
        "conclusion" => "failed",
        "suite_ref" => "workflow_eval.planned_tool_answer.required_v1"
      }
    )

    assert {:ok, _failed_gate} =
             AgenticWorkflows.evaluate_activation_gate(
               runtime_scope,
               failed_version,
               "storefront"
             )

    eval_run_fixture(runtime_scope, workflow, stale_version,
      graph_hash: "old-graph-hash",
      conclusion: "passed",
      report_json: %{
        "conclusion" => "passed",
        "suite_ref" => "workflow_eval.planned_tool_answer.required_v1"
      }
    )

    assert {:ok, _stale_gate} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, stale_version, "storefront")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{failed_version.public_id}"
      )

    assert html =~ "required_eval_failed"
    assert has_element?(view, "[data-confirm-activation][disabled]")

    html =
      render_patch(
        view,
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{stale_version.public_id}"
      )

    assert html =~ "graph_hash_mismatch"
    assert html =~ "stale_eval"
    assert has_element?(view, "[data-confirm-activation][disabled]")
  end

  test "tenant builder sets and clears activation kill switch", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Kill Switch Store")
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer", name: "Kill Switch")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    activation_eval_fixture(runtime_scope, workflow, version, "storefront")

    assert {:ok, _gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, "storefront")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert html =~ "Activation kill switch"
    refute has_element?(view, "[data-confirm-activation][disabled]")

    assert render_click(element(view, "[data-confirm-set-kill-switch]")) =~
             "Confirm kill switch"

    html = render_click(element(view, "[data-set-kill-switch]"))

    assert html =~ "Activation kill switch set."
    assert html =~ "disabled_by_kill_switch"
    assert html =~ "operator_requested"
    assert has_element?(view, "[data-confirm-activation][disabled]")

    assert render_click(element(view, "[data-confirm-clear-kill-switch]")) =~
             "Confirm clear"

    html = render_click(element(view, "[data-clear-kill-switch]"))

    assert html =~ "Activation kill switch cleared."
    assert html =~ "default_scope"

    events = Audit.list_events(action: "admin.agentic_workflow.kill_switch")
    assert events |> Enum.map(& &1.metadata["action"]) |> Enum.sort() == ["clear", "set"]

    assert Enum.all?(events, fn event ->
             not String.contains?(inspect(event.metadata), "raw_prompt")
           end)
  end

  test "inactive assistant fails closed during admin activation", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Inactive Assistant Store")
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow =
      workflow_fixture(runtime_scope, key: "inactive_assistant", name: "Inactive Assistant")

    version = workflow_version_fixture(runtime_scope, workflow)

    activation_eval_fixture(runtime_scope, workflow, version, "storefront")

    assert {:ok, _gate_decision} =
             AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, "storefront")

    runtime_scope.assistant_id
    |> Assistants.get_assistant!()
    |> Assistants.disable_assistant()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

    assert render_click(element(view, "[data-confirm-activation]")) =~ "Confirm activation"
    html = render_click(element(view, "[data-activate-version]"))

    assert html =~ "Inactive assistants cannot be assigned."

    assert {:error, :assistant_not_found} =
             AgenticWorkflows.active_assignment_summary(
               Tenants.scope_for_tenant(tenant),
               "storefront",
               "development"
             )
  end

  test "tenant builder validates pasted source bundle and records safe audit event", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    workflow = workflow_fixture(scope, key: "planned_tool_answer", name: "Planned Tool Answer")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows")

    assert html =~ "Upload or paste Mermaid plus metadata"

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}")

    html =
      render_submit(view, "validate_source_bundle", %{
        "intent" => "validate",
        "source_bundle" => source_bundle_params(workflow)
      })

    assert html =~ "Source bundle report"
    assert html =~ "source_bundle_valid"

    [event] = Audit.list_events(action: "admin.agentic_workflow.validate")
    assert event.tenant_id == tenant.id
    assert event.target_type == "agentic_workflow"
    assert event.metadata["workflow_ref"] == workflow.key
    refute inspect(event.metadata) =~ "planned_tool_answer.mmd"
  end

  test "tenant builder creates workflow and valid version snapshot from pasted source bundle", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows")

    html =
      render_submit(view, "validate_source_bundle", %{
        "intent" => "create_version",
        "source_bundle" =>
          source_bundle_params(%{key: "planned_tool_answer", name: "Planned Tool Answer"})
      })

    assert html =~ "Workflow version snapshot created."
    assert [workflow] = AgenticWorkflows.list_workflows(scope, key: "planned_tool_answer")
    assert [version] = AgenticWorkflows.list_versions(scope, workflow)
    assert version.validation_status == "valid"
    assert version.created_by_id == operator.id

    [event] = Audit.list_events(action: "admin.agentic_workflow.version.create")
    assert event.target_id == version.public_id
    assert event.metadata["version_number"] == version.version_number
    refute inspect(event.metadata) =~ "aapv_"
  end

  test "unsafe source bundle validation clears browser-visible source text", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture()

    unsafe_sidecar =
      "planned_tool_answer.sidecar.json"
      |> fixture_json!()
      |> Map.put("token", "aapv_int_DO_NOT_RENDER")

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows")

    html =
      render_submit(view, "validate_source_bundle", %{
        "intent" => "validate",
        "source_bundle" =>
          source_bundle_params(%{key: "unsafe_bundle", name: "Unsafe Bundle"},
            sidecar_json: unsafe_sidecar
          )
      })

    assert html =~ "Unsafe workflow artifact content was rejected and cleared."
    assert html =~ "unsafe_schema_metadata"
    refute html =~ "aapv_int_DO_NOT_RENDER"
  end

  test "tenant builder validates uploaded source bundle files", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/workflows")

    mermaid_upload =
      file_input(view, "#workflow-source-bundle-form", :mermaid_source, [
        %{name: "planned_tool_answer.mmd", content: fixture_text!("planned_tool_answer.mmd")}
      ])

    sidecar_upload =
      file_input(view, "#workflow-source-bundle-form", :sidecar_json, [
        %{
          name: "planned_tool_answer.sidecar.json",
          content: Jason.encode!(fixture_json!("planned_tool_answer.sidecar.json"))
        }
      ])

    compiled_upload =
      file_input(view, "#workflow-source-bundle-form", :compiled_workflow_json, [
        %{
          name: "planned_tool_answer.compiled.example.json",
          content: Jason.encode!(fixture_json!("planned_tool_answer.compiled.example.json"))
        }
      ])

    assert render_upload(mermaid_upload, "planned_tool_answer.mmd") =~ "Agentic workflows"

    assert render_upload(sidecar_upload, "planned_tool_answer.sidecar.json") =~
             "Agentic workflows"

    assert render_upload(compiled_upload, "planned_tool_answer.compiled.example.json") =~
             "Agentic workflows"

    html =
      render_submit(view, "validate_source_bundle", %{
        "intent" => "validate",
        "source_bundle" =>
          source_bundle_params(%{key: "planned_tool_answer", name: "Planned Tool Answer"},
            mermaid_source: "",
            sidecar_json_text: "",
            compiled_workflow_json_text: ""
          )
      })

    assert html =~ "Source bundle report"
    assert html =~ "source_bundle_valid"
  end

  defp source_bundle_params(workflow, overrides \\ %{}) do
    sidecar_json =
      option(overrides, :sidecar_json, fixture_json!("planned_tool_answer.sidecar.json"))

    compiled_json = fixture_json!("planned_tool_answer.compiled.example.json")

    %{
      "workflow_key" => workflow.key,
      "workflow_name" => workflow.name,
      "version_label" => "Admin fixture version",
      "mermaid_source" =>
        option(overrides, :mermaid_source, fixture_text!("planned_tool_answer.mmd")),
      "sidecar_json_text" => option(overrides, :sidecar_json_text, Jason.encode!(sidecar_json)),
      "compiled_workflow_json_text" =>
        option(overrides, :compiled_workflow_json_text, Jason.encode!(compiled_json)),
      "persist_invalid" => option(overrides, :persist_invalid, "false")
    }
  end

  defp changed_context_policy do
    sidecar = fixture_json!("planned_tool_answer.sidecar.json")
    compiled = fixture_json!("planned_tool_answer.compiled.example.json")

    sidecar
    |> context_memory_policy_fixture(compiled)
    |> put_in(["retrieval", "top_k"], 9)
  end

  defp record_canary_turn(scope, assignment, version) do
    record_assignment_turn(scope, assignment, version, "assignment_canary", "Canary readiness")
  end

  defp record_default_turn(scope, assignment, version) do
    record_assignment_turn(scope, assignment, version, "assignment_default", "Default readiness")
  end

  defp record_assignment_turn(scope, assignment, version, rollout_scope, content) do
    assignment = Repo.preload(assignment, :workflow)
    session = chat_session_fixture(scope)

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, content,
        client_turn_id: "workflow_builder_readiness_#{System.unique_integer([:positive])}",
        enqueue?: false
      )

    %WorkflowStep{}
    |> WorkflowStep.create_changeset(%{
      scope_type: "tenant",
      tenant_id: scope.tenant_id,
      chat_turn_id: turn.id,
      step_index: 1,
      stage: "planner",
      status: "succeeded",
      metadata: %{
        "workflow_runtime_source" => "assignment",
        "workflow_public_id" => assignment.workflow.public_id,
        "workflow_version_public_id" => version.public_id,
        "assignment_public_id" => assignment.public_id,
        "environment" => "staging",
        "rollout_scope" => rollout_scope,
        "adoption_decision" => "selected"
      }
    })
    |> Repo.insert!()
  end

  defp option(opts, key, default) when is_list(opts), do: Keyword.get(opts, key, default)
  defp option(%{} = opts, key, default), do: Map.get(opts, key, default)
end
