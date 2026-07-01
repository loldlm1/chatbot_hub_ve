defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompilerTest do
  use ExUnit.Case, async: true

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompileError
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler

  test "compiles a runtime-safe planned_tool_answer contract" do
    assert {:ok, %CompiledWorkflow{} = workflow} =
             Compiler.compile(runtime_safe_compiled_workflow_fixture())

    assert workflow.workflow_key == "planned_tool_answer"
    assert workflow.start_node_id == "turn_start"
    assert workflow.terminal_node_ids == ["respond", "failed_public_safe"]
    assert workflow.hard_limits["max_llm_attempts_per_turn"] == 7
    assert Map.has_key?(workflow.node_index, "planner_initial")
    assert Enum.any?(workflow.edges, &(&1.id == "edge.planner_initial.tools"))

    assert Enum.map(workflow.schema_definitions, & &1.name) == [
             "assistant_turn_plan",
             "assistant_answer"
           ]
  end

  test "rejects the docs compiled fixture while it remains example-only" do
    assert {:error, %CompileError{issues: issues}} =
             Compiler.compile(fixture_json!("planned_tool_answer.compiled.example.json"))

    assert_issue(issues, "example_runtime_artifact")
    assert_issue(issues, "not_runtime_artifact")
    assert_issue(issues, "unsupported_runtime_kind")
  end

  test "rejects placeholder source hashes" do
    compiled =
      runtime_safe_compiled_workflow_fixture(%{
        "source_manifest" => %{"graph_hash" => "placeholder-until-compiler-implementation"}
      })

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "invalid_source_hash")
  end

  test "rejects missing hard limits and loop caps" do
    compiled =
      update_in(
        runtime_safe_compiled_workflow_fixture(),
        ["execution", "hard_limits"],
        &Map.delete(&1, "max_tool_rounds")
      )

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "missing_hard_limit")
    assert_issue(issues, "missing_loop_cap")
  end

  test "rejects duplicate node IDs" do
    compiled =
      update_in(runtime_safe_compiled_workflow_fixture(), ["nodes"], fn [first | _rest] = nodes ->
        [first | nodes]
      end)

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "duplicate_node_id")
  end

  test "rejects unsupported node kind and agent type" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> update_node("planner_initial", &Map.put(&1, "agent_type", "text"))
      |> update_node("execute_tools", &Map.put(&1, "kind", "custom"))

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "unsupported_agent_type")
    assert_issue(issues, "unsupported_node_kind")
  end

  test "rejects unsupported operation type" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> update_node("execute_tools", &Map.put(&1, "operation_type", "send_email"))

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "unsupported_operation_type")
  end

  test "rejects unknown edge node refs" do
    compiled =
      update_in(runtime_safe_compiled_workflow_fixture(), ["edges"], fn [first | rest] ->
        [Map.put(first, "to", "missing_node") | rest]
      end)

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "unknown_edge_node")
  end

  test "rejects schema ref and predicate validation failures" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> update_node("planner_initial", &Map.put(&1, "schema_ref", "unknown_schema"))

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "schema_ref_not_found")
  end

  test "rejects unknown predicate paths before execution" do
    compiled =
      update_edge("edge.planner_initial.fast_response", fn edge ->
        put_in(edge, ["condition", "all"], [
          %{"path" => "planner_initial.output.unknown", "op" => "eq", "value" => true}
        ])
      end)

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "unknown_predicate_path")
  end

  test "rejects invalid context mappings" do
    compiled =
      update_in(
        runtime_safe_compiled_workflow_fixture(),
        ["context_mappings"],
        fn [mapping | rest] ->
          [Map.put(mapping, "from", "planner_initial.output.unknown") | rest]
        end
      )

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "invalid_context_mapping")
  end

  test "rejects unsafe audit projection metadata without echoing values" do
    compiled =
      put_in(
        runtime_safe_compiled_workflow_fixture(),
        ["audit_projection", "raw_prompt"],
        "private prompt"
      )

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "unsafe_runtime_artifact")
    refute inspect(issues) =~ "private prompt"
  end

  test "compile! raises safe compile error" do
    assert_raise CompileError, "compiled workflow is not executable", fn ->
      Compiler.compile!(fixture_json!("planned_tool_answer.compiled.example.json"))
    end
  end

  defp update_node(compiled, node_id, fun) do
    update_in(compiled, ["nodes"], fn nodes ->
      Enum.map(nodes, fn
        %{"id" => ^node_id} = node -> fun.(node)
        node -> node
      end)
    end)
  end

  defp update_edge(edge_id, fun) do
    update_in(runtime_safe_compiled_workflow_fixture(), ["edges"], fn edges ->
      Enum.map(edges, fn
        %{"id" => ^edge_id} = edge -> fun.(edge)
        edge -> edge
      end)
    end)
  end

  defp assert_issue(issues, code) do
    assert Enum.any?(issues, &(&1.code == code || &1[:code] == code)),
           "expected issue #{inspect(code)}, got #{inspect(issues)}"
  end
end
