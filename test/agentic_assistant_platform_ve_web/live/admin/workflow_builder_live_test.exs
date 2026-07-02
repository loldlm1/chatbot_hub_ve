defmodule AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilderLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Audit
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

  test "tenant builder activates a valid workflow version and records safe audit", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Activation Store")
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow =
      workflow_fixture(runtime_scope, key: "activate_workflow", name: "Activate Workflow")

    version =
      workflow_version_fixture(runtime_scope, workflow, version_label: "Activation target")

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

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
    refute inspect(event.metadata) =~ "mermaid"
    refute inspect(event.metadata) =~ "aapv_"
  end

  test "organization builder activates a valid catalog workflow version", %{conn: conn} do
    operator = operator_fixture()
    organization = organization_fixture(name: "Activation Mall")
    runtime_scope = organization_runtime_scope_fixture(organization)

    workflow =
      organization_workflow_fixture(organization,
        key: "organization_activation",
        name: "Organization Activation"
      )

    version = workflow_version_fixture(organization, workflow, version_label: "Org activation")

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/organizations/#{organization.id}/workflows?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )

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

  test "inactive assistant fails closed during admin activation", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Inactive Assistant Store")
    runtime_scope = tenant_runtime_scope_fixture(tenant)

    workflow =
      workflow_fixture(runtime_scope, key: "inactive_assistant", name: "Inactive Assistant")

    version = workflow_version_fixture(runtime_scope, workflow)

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

  defp option(opts, key, default) when is_list(opts), do: Keyword.get(opts, key, default)
  defp option(%{} = opts, key, default), do: Map.get(opts, key, default)
end
