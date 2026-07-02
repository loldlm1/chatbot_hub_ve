defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ManifestProjectionPolicyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ManifestProjectionPolicy

  test "normalizes canonical manifest and workflow state projections" do
    policy = context_policy()

    assert {:ok, summary} =
             ManifestProjectionPolicy.normalize(
               policy["manifest_projection"],
               policy["workflow_state_projection"]
             )

    assert summary["manifest_projection"]["id"] == "projection.context.safe_manifest_v1"
    assert "content_hashes" in summary["manifest_projection"]["include"]
    assert "prompt_bodies" in summary["manifest_projection"]["exclude"]
    assert summary["workflow_state_projection"]["id"] == "projection.workflow_state.safe_v1"
    assert "selected_node_ids" in summary["workflow_state_projection"]["include"]
    assert ArtifactSafety.safe?(summary)
  end

  test "rejects prompt bodies in manifest include fields" do
    policy =
      context_policy()
      |> update_in(["manifest_projection", "include"], &["prompt_bodies" | &1])

    assert {:error, issues} =
             ManifestProjectionPolicy.normalize(
               policy["manifest_projection"],
               policy["workflow_state_projection"]
             )

    assert_issue(
      issues,
      "unsafe_manifest_projection",
      "#/context_policy/manifest_projection/include/0"
    )
  end

  test "rejects unsafe workflow state projection fields" do
    policy =
      context_policy()
      |> update_in(["workflow_state_projection", "include"], &["message_content" | &1])

    assert {:error, issues} =
             ManifestProjectionPolicy.normalize(
               policy["manifest_projection"],
               policy["workflow_state_projection"]
             )

    assert_issue(
      issues,
      "unsafe_manifest_projection",
      "#/context_policy/workflow_state_projection/include/0"
    )
  end

  test "rejects token-like projection values without echoing them" do
    token = "Bearer aapv_int_private_token"

    policy =
      context_policy()
      |> update_in(["manifest_projection", "include"], &[token | &1])

    assert {:error, issues} =
             ManifestProjectionPolicy.normalize(
               policy["manifest_projection"],
               policy["workflow_state_projection"]
             )

    assert Enum.any?(issues, &(&1.code == "unsafe_context_policy"))
    refute inspect(issues) =~ token
  end

  defp assert_issue(issues, code, path) do
    assert Enum.any?(issues, &(&1.code == code and &1.path == path)),
           "expected #{code} at #{path}, got: #{inspect(issues)}"
  end

  defp context_policy do
    fixture_json!("planned_tool_answer.sidecar.json")
    |> get_in(["policies", "context"])
  end

  defp fixture_json!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
    |> Jason.decode!()
  end

  defp fixture_path(filename) do
    Path.expand("../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
  end
end
