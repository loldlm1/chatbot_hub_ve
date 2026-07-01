defmodule AgenticAssistantPlatformVe.AgenticWorkflowsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants

  test "workflow changesets enforce owner scope and generated public ids" do
    tenant = tenant_fixture()
    organization = organization_fixture()

    assert {:ok, %Workflow{} = workflow} =
             %Workflow{}
             |> Workflow.create_changeset(%{
               owner_scope_type: "tenant",
               tenant_id: tenant.id,
               key: "planned_tool_answer",
               name: "Planned Tool Answer"
             })
             |> Repo.insert()

    assert workflow.public_id =~ ~r/^wf_/

    assert {:error, changeset} =
             %Workflow{}
             |> Workflow.create_changeset(%{
               owner_scope_type: "tenant",
               tenant_id: tenant.id,
               organization_id: organization.id,
               key: "mixed_owner",
               name: "Mixed Owner"
             })
             |> Repo.insert()

    assert %{organization_id: [_message]} = errors_on(changeset)
  end

  test "workflow keys are unique per owner" do
    tenant = tenant_fixture()

    assert {:ok, _workflow} =
             %Workflow{}
             |> Workflow.create_changeset(%{
               owner_scope_type: "tenant",
               tenant_id: tenant.id,
               key: "planned_tool_answer",
               name: "Planned Tool Answer"
             })
             |> Repo.insert()

    assert {:error, changeset} =
             %Workflow{}
             |> Workflow.create_changeset(%{
               owner_scope_type: "tenant",
               tenant_id: tenant.id,
               key: "planned_tool_answer",
               name: "Duplicate Planned Tool Answer"
             })
             |> Repo.insert()

    assert %{tenant_id: [_message]} = errors_on(changeset)
  end

  test "workflow versions persist valid and invalid snapshots but reject unsafe artifacts" do
    workflow = workflow_fixture()

    assert {:ok, %WorkflowVersion{} = version} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow, validation_status: "valid")
             )
             |> Repo.insert()

    assert version.public_id =~ ~r/^wfv_/
    assert version.validation_status == "valid"

    assert {:ok, %WorkflowVersion{} = invalid_version} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow,
                 version_number: 2,
                 validation_status: "invalid",
                 validation_report_json: %{"errors" => [%{"code" => "missing_schema_ref"}]}
               )
             )
             |> Repo.insert()

    assert invalid_version.validation_status == "invalid"

    assert {:error, changeset} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow,
                 version_number: 3,
                 metadata: %{"nested" => [%{"provider_response" => "raw provider body"}]}
               )
             )
             |> Repo.insert()

    assert %{metadata: [_message]} = errors_on(changeset)
  end

  test "workflow version numbers are unique per workflow" do
    workflow = workflow_fixture()
    attrs = valid_version_attrs(workflow)

    assert {:ok, _version} =
             %WorkflowVersion{} |> WorkflowVersion.create_changeset(attrs) |> Repo.insert()

    assert {:error, changeset} =
             %WorkflowVersion{} |> WorkflowVersion.create_changeset(attrs) |> Repo.insert()

    assert %{agentic_workflow_id: [_message]} = errors_on(changeset)
  end

  test "assignment changesets enforce owner scope and one active assignment per owner surface" do
    tenant = tenant_fixture()
    workflow = workflow_fixture(tenant)
    version = workflow_version_fixture(workflow)
    {:ok, assistant} = Assistants.ensure_default_tenant_assistant(tenant)

    attrs = %{
      owner_scope_type: "tenant",
      tenant_id: tenant.id,
      assistant_id: assistant.id,
      agentic_workflow_id: workflow.id,
      agentic_workflow_version_id: version.id,
      assistant_surface: "storefront",
      environment: "development",
      rollout_scope: "default",
      activation_reason: "initial"
    }

    assert {:ok, %Assignment{} = assignment} =
             %Assignment{} |> Assignment.create_changeset(attrs) |> Repo.insert()

    assert assignment.public_id =~ ~r/^wfa_/

    assert {:error, changeset} =
             %Assignment{} |> Assignment.create_changeset(attrs) |> Repo.insert()

    assert %{tenant_id: [_message]} = errors_on(changeset)
  end

  defp workflow_fixture(tenant \\ tenant_fixture()) do
    {:ok, workflow} =
      %Workflow{}
      |> Workflow.create_changeset(%{
        owner_scope_type: "tenant",
        tenant_id: tenant.id,
        key: "planned_tool_answer_#{System.unique_integer([:positive])}",
        name: "Planned Tool Answer"
      })
      |> Repo.insert()

    workflow
  end

  defp workflow_version_fixture(%Workflow{} = workflow) do
    {:ok, version} =
      %WorkflowVersion{}
      |> WorkflowVersion.create_changeset(valid_version_attrs(workflow))
      |> Repo.insert()

    version
  end

  defp valid_version_attrs(%Workflow{} = workflow, overrides \\ []) do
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
      schema_refs: %{"items" => []},
      prompt_refs: %{"items" => []},
      tool_grant_refs: %{"items" => []},
      model_route_policy: %{},
      context_memory_policy: %{},
      retry_timeout_budget_policy: %{},
      approval_policy: %{},
      compiler_name: "phase_59_test",
      compiler_version: "phase_59",
      compiler_contract_version: "phase_58",
      metadata: %{}
    }
    |> Map.merge(Map.new(overrides))
  end

  defp fixture_json!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
    |> Jason.decode!()
  end

  defp fixture_text!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
  end

  defp fixture_path("planned_tool_answer.mmd") do
    Path.expand("../../docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd", __DIR__)
  end

  defp fixture_path(filename) do
    Path.expand("../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
  end
end
