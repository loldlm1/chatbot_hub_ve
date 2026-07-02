defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRoutingPersistenceTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  test "valid workflow versions require computed schema refs" do
    workflow = workflow_fixture()

    assert {:ok, version} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(valid_version_attrs(workflow))
             |> Repo.insert()

    assert %{"items" => [_planner_ref, _answer_ref]} = version.schema_refs
    assert %{"items" => [_grant_ref]} = version.tool_grant_refs
  end

  test "valid workflow versions reject missing tool grant refs" do
    workflow = workflow_fixture()

    assert {:error, changeset} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow, tool_grant_refs: %{"items" => []})
             )
             |> Repo.insert()

    assert %{tool_grant_refs: [_message]} = errors_on(changeset)
  end

  test "valid workflow versions reject missing schema refs" do
    workflow = workflow_fixture()

    assert {:error, changeset} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow, schema_refs: %{"items" => []})
             )
             |> Repo.insert()

    assert %{schema_refs: [_message]} = errors_on(changeset)
  end

  test "valid workflow versions reject placeholder schema ref hashes" do
    workflow = workflow_fixture()

    assert {:error, changeset} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow,
                 schema_refs: %{
                   "items" => [
                     %{
                       "name" => "assistant_turn_plan",
                       "version" => "current",
                       "source" =>
                         "AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0",
                       "hash" => "placeholder-until-phase-58"
                     }
                   ]
                 }
               )
             )
             |> Repo.insert()

    assert %{schema_refs: [_message]} = errors_on(changeset)
  end

  test "invalid workflow versions can persist missing schema refs for review" do
    workflow = workflow_fixture()

    assert {:ok, version} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow,
                 validation_status: "invalid",
                 schema_refs: %{"items" => []},
                 validation_report_json: %{
                   "errors" => [
                     %{"code" => "schema_ref_not_found", "message" => "Schema ref is missing"}
                   ]
                 }
               )
             )
             |> Repo.insert()

    assert version.validation_status == "invalid"
    assert version.schema_refs == %{"items" => []}
  end

  test "validate_and_create_version persists valid tenant source bundles" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope)

    assert {:ok, version} =
             AgenticWorkflows.validate_and_create_version(
               scope,
               workflow,
               valid_version_attrs(workflow)
             )

    assert version.validation_status == "valid"
    assert version.validation_report_json["valid"] == true
    assert %{"items" => [planner_ref, answer_ref]} = version.schema_refs
    assert %{"items" => [grant_ref]} = version.tool_grant_refs
    assert %{"items" => [approval_item]} = version.approval_policy

    assert version.context_memory_policy["context_policy_ref"] ==
             "policy.context.storefront_context_v1"

    assert version.context_memory_policy["prompt_content_visibility"] == "metadata_only"
    assert version.context_memory_policy["retrieval"]["scope_source"] == "trusted_runtime_scope"
    assert version.context_memory_policy["retrieval"]["top_k"] == 5
    assert planner_ref["name"] == "assistant_turn_plan"
    assert answer_ref["name"] == "assistant_answer"
    assert grant_ref["id"] == "grant.storefront_catalog_read_only"
    assert approval_item["approval_required"] == false
    refute SchemaDefinition.placeholder_hash?(planner_ref["hash"])
    refute SchemaDefinition.placeholder_hash?(answer_ref["hash"])
  end

  test "validate_and_create_version can persist invalid source bundles for review" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope)

    attrs =
      workflow
      |> valid_version_attrs()
      |> Map.update!(:compiled_workflow_json, fn compiled ->
        update_in(compiled, ["nodes"], fn nodes ->
          Enum.map(nodes, fn
            %{"id" => "planner_initial"} = node -> Map.delete(node, "schema_ref")
            node -> node
          end)
        end)
      end)
      |> Map.put(:persist_invalid, true)

    assert {:ok, version} =
             AgenticWorkflows.validate_and_create_version(scope, workflow, attrs)

    assert version.validation_status == "invalid"
    assert version.validation_report_json["valid"] == false

    assert Enum.any?(
             version.validation_report_json["errors"],
             &(&1["code"] == "schema_ref_not_found")
           )

    assert version.context_memory_policy["context_policy_ref"] ==
             "policy.context.storefront_context_v1"
  end

  test "validate_and_create_version preserves organization owner checks" do
    organization = organization_fixture()
    other_organization = organization_fixture()
    workflow = organization_workflow_fixture(organization)

    assert {:ok, version} =
             AgenticWorkflows.validate_and_create_version(
               organization,
               workflow,
               valid_version_attrs(workflow)
             )

    assert version.validation_status == "valid"

    assert {:error, :not_found} =
             AgenticWorkflows.validate_and_create_version(
               other_organization,
               workflow,
               valid_version_attrs(workflow)
             )
  end
end
