defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SimulationTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation

  describe "list_simulation_scenarios/3" do
    test "returns scenarios for an active owner-scoped workflow" do
      scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")

      scenarios = AgenticWorkflows.list_simulation_scenarios(scope, workflow)

      assert Enum.any?(scenarios, &(&1.id == "fast_answer"))
      assert Enum.all?(scenarios, &ArtifactSafety.safe?/1)
    end

    test "returns an empty list for cross-owner workflows" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")

      assert AgenticWorkflows.list_simulation_scenarios(other_scope, workflow) == []
    end
  end

  describe "simulate_version/5" do
    test "simulates a valid tenant planned tool answer version" do
      scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")
      version = runtime_safe_version_fixture(scope, workflow)

      assert {:ok, result} =
               AgenticWorkflows.simulate_version(scope, workflow, version, "fast_answer")

      assert result.result_status == "ok"
      assert result.scenario.id == "fast_answer"
      assert result.terminal.node_id == "respond"
      assert "planner_initial" in result.selected_node_ids
      assert "edge.planner_initial.fast_response" in result.selected_edge_ids

      assert Enum.any?(
               result.condition_results,
               &(&1["edge_id"] == "edge.planner_initial.fast_response")
             )

      assert result.compact_loop != []
      assert result.budget_estimate.approximate? == true
      assert ArtifactSafety.safe?(result)

      rendered = inspect(result)
      refute rendered =~ "raw_prompt"
      refute rendered =~ "provider_response"
      refute rendered =~ "tool_result"
      refute rendered =~ "aapv_"
    end

    test "projects tool authorization without raw tool arguments" do
      scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")
      version = runtime_safe_version_fixture(scope, workflow)

      assert {:ok, result} =
               AgenticWorkflows.simulate_version(
                 scope,
                 workflow,
                 version,
                 "tool_assessment_success"
               )

      assert result.result_status == "ok"
      assert result.terminal.node_id == "respond"

      assert Enum.any?(
               result.tool_authorization,
               &(&1["tool_authorization_status"] == "authorized")
             )

      assert Enum.any?(result.tool_authorization, &("search_catalog" in (&1["tool_names"] || [])))

      refute inspect(result, limit: :infinity, printable_limit: :infinity) =~
               "simulation_catalog_lookup"

      assert ArtifactSafety.safe?(result)
    end

    test "projects unauthorized tool calls as safe failed terminal state" do
      scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")
      version = runtime_safe_version_fixture(scope, workflow)

      assert {:ok, result} =
               AgenticWorkflows.simulate_version(
                 scope,
                 workflow,
                 version,
                 "unauthorized_tool_call"
               )

      assert result.result_status == "ok"
      assert result.terminal.node_id == "failed_public_safe"
      assert "edge.tools.failed" in result.selected_edge_ids

      assert Enum.any?(
               result.tool_authorization,
               &(&1["blocked_reason"] in ["unknown_tool", "tool_not_granted"])
             )

      refute inspect(result) =~ "blocked_simulation_request"
      assert ArtifactSafety.safe?(result)
    end

    test "returns safe failed projection for context policy failures" do
      scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")

      compiled =
        runtime_safe_compiled_workflow_fixture()
        |> put_in(["workflow_version", "workflow_key"], workflow.key)
        |> put_in(["context_policy", "agent_memory", "write_executable"], true)

      version =
        runtime_safe_version_fixture(
          scope,
          workflow,
          compiled_workflow_json: compiled
        )

      assert {:error, result} =
               AgenticWorkflows.simulate_version(scope, workflow, version, "fast_answer")

      assert result.result_status == "failed"
      assert result.reason_code == "memory_write_not_executable"
      assert ArtifactSafety.safe?(result)
    end

    test "supports organization owner scope with bounded organization metadata" do
      organization = organization_fixture()
      workflow = organization_workflow_fixture(organization, key: "planned_tool_answer")
      version = runtime_safe_version_fixture(organization, workflow)

      assert {:ok, result} =
               AgenticWorkflows.simulate_version(
                 organization,
                 workflow,
                 version,
                 "fast_answer",
                 allowed_tenant_count: 3
               )

      assert result.workflow.owner_scope_type == "organization"
      assert Enum.any?(result.policy_decisions, &(&1["allowed_tenant_count"] == 3))
      assert ArtifactSafety.safe?(result)
    end

    test "rejects cross-owner simulation" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")
      version = runtime_safe_version_fixture(scope, workflow)

      assert {:error, error} =
               AgenticWorkflows.simulate_version(other_scope, workflow, version, "fast_answer")

      assert error.result_status == "failed"
      assert error.reason_code == "not_found"
      assert ArtifactSafety.safe?(error)
    end

    test "rejects invalid workflow versions" do
      scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")

      version =
        runtime_safe_version_fixture(
          scope,
          workflow,
          validation_status: "invalid",
          validation_report_json: %{"valid" => false, "errors" => []}
        )

      assert {:error, error} =
               AgenticWorkflows.simulate_version(scope, workflow, version, "fast_answer")

      assert error.reason_code == "invalid_version_status"
      assert ArtifactSafety.safe?(error)
    end

    test "returns unsupported projection for unsupported workflow keys" do
      scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "unsupported_workflow")
      version = runtime_safe_version_fixture(scope, workflow)

      assert {:ok, result} =
               AgenticWorkflows.simulate_version(scope, workflow, version, "fast_answer")

      assert result.result_status == "unsupported"
      assert result.reason_code == "unsupported_simulation_handler"
      assert result.trace.event_count == 0
      assert ArtifactSafety.safe?(result)
    end

    test "rejects unknown scenarios for supported workflows" do
      scope = scope_fixture()
      workflow = workflow_fixture(scope, key: "planned_tool_answer")
      version = runtime_safe_version_fixture(scope, workflow)

      assert {:error, error} =
               AgenticWorkflows.simulate_version(scope, workflow, version, "missing")

      assert error.reason_code == "unknown_simulation_scenario"
      assert ArtifactSafety.safe?(error)
    end
  end

  test "simulation audit metadata is bounded and excludes detailed trace events" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")
    version = runtime_safe_version_fixture(scope, workflow)

    assert {:ok, result} =
             AgenticWorkflows.simulate_version(scope, workflow, version, "fast_answer")

    metadata = Simulation.audit_metadata(result)

    assert metadata.result_status == "ok"
    assert metadata.scenario_id == "fast_answer"
    assert metadata.selected_node_count > 0
    refute Map.has_key?(metadata, :trace)
    refute inspect(metadata) =~ "events"
    assert ArtifactSafety.safe?(metadata)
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
