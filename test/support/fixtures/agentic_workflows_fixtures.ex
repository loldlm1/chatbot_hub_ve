defmodule AgenticAssistantPlatformVe.AgenticWorkflowsFixtures do
  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ContextPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrant
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.OrganizationsFixtures
  alias AgenticAssistantPlatformVe.TenantsFixtures

  def unique_workflow_key do
    "planned_tool_answer_#{System.unique_integer([:positive])}"
  end

  def valid_workflow_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      key: unique_workflow_key(),
      name: "Planned Tool Answer",
      description: "Persistence fixture for the planned tool answer workflow.",
      status: "active",
      metadata: %{}
    })
  end

  def workflow_fixture(owner_scope \\ TenantsFixtures.scope_fixture(), attrs \\ %{}) do
    {:ok, workflow} =
      owner_scope
      |> AgenticWorkflows.create_workflow(valid_workflow_attrs(attrs))

    workflow
  end

  def organization_workflow_fixture(
        organization \\ OrganizationsFixtures.organization_fixture(),
        attrs \\ %{}
      ) do
    {:ok, workflow} =
      organization
      |> AgenticWorkflows.create_workflow(valid_workflow_attrs(attrs))

    workflow
  end

  def workflow_version_fixture(owner_scope, %Workflow{} = workflow, attrs \\ %{}) do
    {:ok, version} =
      owner_scope
      |> AgenticWorkflows.create_version(workflow, valid_version_attrs(workflow, attrs))

    version
  end

  def tenant_runtime_scope_fixture(tenant \\ TenantsFixtures.tenant_fixture()) do
    {:ok, runtime_scope} = RuntimeScope.from_tenant(tenant)
    runtime_scope
  end

  def organization_runtime_scope_fixture(
        organization \\ OrganizationsFixtures.organization_fixture()
      ) do
    {:ok, runtime_scope} = RuntimeScope.from_organization(organization)
    runtime_scope
  end

  def assignment_fixture(runtime_scope, version, surface, opts \\ []) do
    {:ok, assignment} = AgenticWorkflows.activate_version(runtime_scope, version, surface, opts)
    assignment
  end

  def valid_version_attrs(%Workflow{} = workflow, overrides \\ %{}) do
    sidecar = fixture_json!("planned_tool_answer.sidecar.json")
    compiled = fixture_json!("planned_tool_answer.compiled.example.json")
    validation_report = fixture_json!("planned_tool_answer.validation-report.example.json")

    %{
      agentic_workflow_id: workflow.id,
      version_number: 1,
      validation_status: "valid",
      mermaid_source: fixture_text!("planned_tool_answer.mmd"),
      sidecar_json: sidecar,
      compiled_workflow_json: compiled,
      validation_report_json: validation_report,
      source_manifest: compiled["source_manifest"] || %{},
      graph_hash: "placeholder-graph-hash",
      sidecar_hash: "placeholder-sidecar-hash",
      compiled_hash: "placeholder-compiled-hash",
      hash_status: "placeholder",
      schema_refs: SchemaRegistry.app_managed_schema_refs(),
      prompt_refs: %{"items" => []},
      tool_grant_refs: storefront_tool_grant_refs(),
      model_route_policy: %{},
      context_memory_policy: context_memory_policy_fixture(sidecar, compiled),
      retry_timeout_budget_policy: %{},
      approval_policy: storefront_approval_policy(),
      compiler_name: "phase_59_test",
      compiler_version: "phase_59",
      compiler_contract_version: "phase_58",
      metadata: %{}
    }
    |> Map.merge(Map.new(overrides))
  end

  def runtime_safe_version_attrs(%Workflow{} = workflow, overrides \\ %{}) do
    compiled =
      overrides
      |> Map.new()
      |> Map.get(:compiled_workflow_json, runtime_safe_compiled_workflow_fixture())
      |> put_in(["workflow_version", "workflow_key"], workflow.key)

    manifest = compiled["source_manifest"] || %{}
    compiler = compiled["compiler"] || %{}

    valid_version_attrs(
      workflow,
      %{
        compiled_workflow_json: compiled,
        source_manifest: manifest,
        graph_hash: manifest["graph_hash"],
        sidecar_hash: manifest["sidecar_hash"],
        compiled_hash: manifest["compiled_hash"],
        hash_status: manifest["hash_status"] || "computed",
        compiler_name: compiler["name"] || "phase_61_runtime_compiler_test",
        compiler_version: compiler["version"] || "phase_61_test",
        compiler_contract_version: compiler["contract_version"] || "phase_61"
      }
      |> Map.merge(Map.new(overrides))
    )
  end

  def runtime_safe_compiled_workflow_fixture(overrides \\ %{}) do
    "planned_tool_answer.compiled.example.json"
    |> fixture_json!()
    |> Map.drop(["example", "not_runtime_artifact"])
    |> Map.put("kind", "compiled_agentic_workflow")
    |> Map.put("compiler", %{
      "name" => "phase_61_runtime_compiler_test",
      "version" => "phase_61_test",
      "contract_version" => "phase_61"
    })
    |> put_in(["source_manifest", "graph_hash"], test_hash("graph"))
    |> put_in(["source_manifest", "sidecar_hash"], test_hash("sidecar"))
    |> put_in(["source_manifest", "compiled_hash"], test_hash("compiled"))
    |> put_in(["source_manifest", "hash_status"], "computed")
    |> deep_merge(overrides)
  end

  def future_approval_required_tool_grant_fixture do
    %{
      "id" => "grant.admin_customer_note_write_approval_required",
      "side_effect_class" => "admin",
      "approval_required" => true,
      "phase_62_executable" => false,
      "tools" => [
        %{
          "name" => "future_admin_customer_note_write",
          "schema_version" => "future_admin_customer_note_write_v1",
          "schema_hash" => String.duplicate("f", 64),
          "source" => "test_future_registry_stub"
        }
      ],
      "argument_policy" => "future_server_validated_before_execution",
      "result_projection" => "future_safe_approval_request_metadata",
      "handoff" => "future_operator_approval_workflow"
    }
  end

  def context_memory_policy_fixture(sidecar, compiled) do
    {policy, []} = ContextPolicy.normalize_bundle(sidecar, compiled)
    policy
  end

  def fixture_json!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
    |> Jason.decode!()
  end

  def fixture_text!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
  end

  defp fixture_path("planned_tool_answer.mmd") do
    Path.expand(
      "../../../docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd",
      __DIR__
    )
  end

  defp fixture_path(filename) do
    Path.expand("../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
  end

  defp storefront_tool_grant_refs do
    {:ok, grant} =
      "planned_tool_answer.sidecar.json"
      |> fixture_json!()
      |> get_in(["tool_grants"])
      |> List.first()
      |> ToolGrant.normalize()

    %{"items" => [ToolGrant.to_ref(grant)]}
  end

  defp storefront_approval_policy do
    {:ok, grant} =
      "planned_tool_answer.sidecar.json"
      |> fixture_json!()
      |> get_in(["tool_grants"])
      |> List.first()
      |> ToolGrant.normalize()

    ToolGrant.approval_summary([grant])
  end

  defp test_hash(label) do
    :crypto.hash(:sha256, label)
    |> Base.encode16(case: :lower)
  end

  defp deep_merge(map, overrides) when is_map(map) and is_map(overrides) do
    Map.merge(map, overrides, fn _key, left, right ->
      if is_map(left) and is_map(right), do: deep_merge(left, right), else: right
    end)
  end
end
