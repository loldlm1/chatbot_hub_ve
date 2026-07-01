defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRoutingPersistenceTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  test "valid workflow versions require computed schema refs" do
    workflow = workflow_fixture()

    assert {:ok, version} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(valid_version_attrs(workflow))
             |> Repo.insert()

    assert %{"items" => [_planner_ref, _answer_ref]} = version.schema_refs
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
end
