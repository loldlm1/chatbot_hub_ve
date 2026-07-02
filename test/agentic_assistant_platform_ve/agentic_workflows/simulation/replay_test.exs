defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.ReplayTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  test "replays safe simulation metadata against the selected version" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")
    version = runtime_safe_version_fixture(scope, workflow)

    {:ok, simulation} =
      AgenticWorkflows.simulate_version(scope, workflow, version, "fast_answer")

    assert {:ok, replay} =
             AgenticWorkflows.replay_simulation_trace(
               scope,
               workflow,
               version,
               simulation.replay_metadata
             )

    assert replay.result_status == "replayed"
    assert replay.terminal.node_id == "respond"
    assert "planner_initial" in replay.selected_node_ids
    assert "edge.planner_initial.fast_response" in replay.selected_edge_ids
    assert replay.step_audit != []
    assert ArtifactSafety.safe?(replay)
    refute inspect(replay) =~ "raw_prompt"
    refute inspect(replay) =~ "provider_response"
    refute inspect(replay) =~ "tool_result"
  end

  test "rejects unsafe replay metadata" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")
    version = runtime_safe_version_fixture(scope, workflow)

    assert {:error, error} =
             AgenticWorkflows.replay_simulation_trace(scope, workflow, version, %{
               "workflow_version_public_id" => version.public_id,
               "raw_prompt" => "private"
             })

    assert error.reason_code == "unsupported_replay_metadata"
    assert ArtifactSafety.safe?(error)
  end

  test "rejects oversized replay metadata" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")
    version = runtime_safe_version_fixture(scope, workflow)

    assert {:error, error} =
             AgenticWorkflows.replay_simulation_trace(scope, workflow, version, %{
               "workflow_version_public_id" => version.public_id,
               "selected_node_ids" => Enum.map(1..90, &"node_#{&1}")
             })

    assert error.reason_code == "oversized_replay_metadata"
  end

  test "rejects workflow version mismatches" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")
    version = runtime_safe_version_fixture(scope, workflow)
    other_version = runtime_safe_version_fixture(scope, workflow)

    metadata = %{
      "workflow_version_public_id" => other_version.public_id,
      "selected_node_ids" => ["planner_initial"]
    }

    assert {:error, error} =
             AgenticWorkflows.replay_simulation_trace(scope, workflow, version, metadata)

    assert error.reason_code == "workflow_version_mismatch"
  end

  test "reports hash mismatches and missing graph entities as safe warnings" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")
    version = runtime_safe_version_fixture(scope, workflow)

    metadata = %{
      "workflow_version_public_id" => version.public_id,
      "graph_hash" => String.duplicate("0", 64),
      "compiled_hash" => String.duplicate("1", 64),
      "selected_node_ids" => ["planner_initial", "missing_node"],
      "selected_edge_ids" => ["edge.planner_initial.fast_response", "edge.missing"],
      "condition_results" => [
        %{"edge_id" => "edge.planner_initial.fast_response", "result" => true}
      ],
      "terminal_status" => "respond",
      "terminal_node_id" => "respond"
    }

    assert {:ok, replay} =
             AgenticWorkflows.replay_simulation_trace(scope, workflow, version, metadata)

    warning_codes = Enum.map(replay.warnings, & &1.code)
    assert "graph_hash_mismatch" in warning_codes
    assert "compiled_hash_mismatch" in warning_codes
    assert "missing_replayed_nodes" in warning_codes
    assert "missing_replayed_edges" in warning_codes
    assert Enum.any?(replay.overlay.nodes, &(&1[:missing?] == true))
    assert Enum.any?(replay.overlay.edges, &(&1[:missing?] == true))
    assert ArtifactSafety.safe?(replay)
  end

  test "safe historical metadata hook returns unavailable without fetching raw turns" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")
    version = runtime_safe_version_fixture(scope, workflow)

    assert {:error, error} =
             AgenticWorkflows.latest_trace_replay_metadata(scope, workflow, version)

    assert error.reason_code == "historical_trace_unavailable"
    assert ArtifactSafety.safe?(error)
  end

  defp runtime_safe_version_fixture(owner_scope, workflow, attrs \\ []) do
    {:ok, version} =
      AgenticWorkflows.create_version(
        owner_scope,
        workflow,
        runtime_safe_version_attrs(workflow, Map.new(attrs))
      )

    version
  end
end
