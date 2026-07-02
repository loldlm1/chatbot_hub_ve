defmodule AgenticAssistantPlatformVe.AgenticWorkflows.VersionDiffTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.VersionDiff

  test "returns an unchanged same-version diff" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope)
    version = workflow_version_fixture(scope, workflow, version_label: "same")

    assert {:ok, diff} = VersionDiff.compare_versions(version, version)

    assert diff.summary.same_version?
    assert diff.summary.added_count == 0
    assert diff.summary.removed_count == 0
    assert diff.summary.changed_count == 0
    assert diff.summary.unchanged_count > 0
  end

  test "detects schema, tool grant, and policy changes through safe projections" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope)

    base = workflow_version_fixture(scope, workflow, version_label: "base")

    compare =
      workflow_version_fixture(scope, workflow,
        version_label: "changed",
        compiled_workflow_json: changed_schema_and_tool_compiled(),
        context_memory_policy: changed_context_policy()
      )

    assert {:ok, diff} = VersionDiff.compare_versions(base, compare)

    refute diff.summary.same_version?
    assert diff.summary.changed_count >= 3
    assert diff.summary.activation_relevant_count >= 3

    assert ["hash"] = changed_fields(diff, "schemas", "assistant_turn_plan:current")

    assert "approval_required" in changed_fields(
             diff,
             "tool_grants",
             "grant.storefront_catalog_read_only"
           )

    assert "top_k" in changed_fields(diff, "policies", "top_k")

    rendered = inspect(diff)
    refute rendered =~ "raw_prompt"
    refute rendered =~ "provider_response"
    refute rendered =~ "tool_result"
  end

  test "compares invalid versions but keeps owner scope enforced by context wrapper" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    workflow = workflow_fixture(scope)
    base = workflow_version_fixture(scope, workflow, validation_status: "valid")
    invalid = workflow_version_fixture(scope, workflow, validation_status: "invalid")

    assert {:ok, diff} =
             AgenticWorkflows.diff_versions(scope, workflow, base.public_id, invalid.public_id)

    assert diff.compare_version.validation_status == "invalid"

    assert {:error, :not_found} =
             AgenticWorkflows.diff_versions(
               other_scope,
               workflow,
               base.public_id,
               invalid.public_id
             )
  end

  test "rejects cross-workflow version comparison" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope)
    other_workflow = workflow_fixture(scope)
    version = workflow_version_fixture(scope, workflow)
    other_version = workflow_version_fixture(scope, other_workflow)

    assert {:error, :workflow_mismatch} =
             VersionDiff.compare_versions(version, other_version)
  end

  defp changed_fields(diff, group_key, item_key) do
    diff.groups
    |> Enum.find(&(&1.key == group_key))
    |> Map.fetch!(:changed)
    |> Enum.find(&(&1.key == item_key))
    |> Map.fetch!(:fields)
  end

  defp changed_schema_and_tool_compiled do
    "planned_tool_answer.compiled.example.json"
    |> fixture_json!()
    |> update_in(["schema_definitions", Access.at(0)], fn schema ->
      Map.put(schema, "hash", String.duplicate("a", 64))
    end)
    |> update_in(["tool_grants", Access.at(0)], fn grant ->
      Map.put(grant, "approval_required", true)
    end)
  end

  defp changed_context_policy do
    sidecar = fixture_json!("planned_tool_answer.sidecar.json")
    compiled = fixture_json!("planned_tool_answer.compiled.example.json")

    sidecar
    |> context_memory_policy_fixture(compiled)
    |> put_in(["retrieval", "top_k"], 9)
  end
end
