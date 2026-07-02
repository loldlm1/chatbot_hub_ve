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

    assert [grant] = workflow.tool_grants
    assert grant.id == "grant.storefront_catalog_read_only"
    assert grant.side_effect_class == "read_only"
    assert grant.approval_required == false
    assert Map.fetch!(workflow.tool_grant_index, grant.id) == grant

    assert Enum.map(grant.tools, & &1["name"]) == [
             "search_catalog",
             "search_products",
             "get_product_context",
             "get_live_facts"
           ]

    assert workflow.context_policy["context_policy_ref"] == "policy.context.storefront_context_v1"
    assert workflow.context_policy["prompt_content_visibility"] == "metadata_only"
    assert workflow.memory_policy["agent_memory"]["write_executable"] == false
    assert workflow.retrieval_policy["retrieval"]["scope_source"] == "trusted_runtime_scope"
    assert workflow.retrieval_policy["retrieval"]["top_k"] == 5

    assert workflow.manifest_projection_policy["manifest_projection"]["id"] ==
             "projection.context.safe_manifest_v1"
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

  test "rejects missing compiled context policy" do
    compiled = Map.delete(runtime_safe_compiled_workflow_fixture(), "context_policy")

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "invalid_context_policy")
  end

  test "rejects context operation refs that do not match the policy" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> update_node("assemble_context", &Map.put(&1, "policy_ref", "policy.context.unknown"))

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "context_policy_ref_not_found")
  end

  test "rejects executable memory writes in compiled policy" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> put_in(["context_policy", "agent_memory", "write_executable"], true)

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "memory_write_not_executable")
  end

  test "rejects compiled retrieval scope expansion" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> put_in(["context_policy", "retrieval", "allowed_tenant_ids"], [1, 2])

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "retrieval_scope_expansion_forbidden")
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

  test "rejects missing compiled tool grants before execution" do
    compiled = Map.delete(runtime_safe_compiled_workflow_fixture(), "tool_grants")

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "invalid_tool_grant")
    assert_issue(issues, "unknown_tool_grant_ref")
  end

  test "rejects unknown compiled tool grant refs before execution" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> update_node("tool_orchestrator", &Map.put(&1, "tool_grant_ref", "grant.unknown"))
      |> update_node("execute_tools", &Map.put(&1, "tool_grant_ref", "grant.unknown"))

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "unknown_tool_grant_ref")
  end

  test "rejects compiled tool grant schema hash mismatches" do
    compiled =
      update_in(runtime_safe_compiled_workflow_fixture(), ["tool_grants"], fn [grant | rest] ->
        [put_in(grant, ["tools", Access.at(0), "schema_hash"], String.duplicate("0", 64)) | rest]
      end)

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "tool_schema_hash_mismatch")
  end

  test "rejects execute_tools side-effect mismatches" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> update_node("execute_tools", &Map.put(&1, "side_effect_class", "write"))

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "tool_side_effect_class_mismatch")
  end

  test "rejects approval-required executable grants at compile time" do
    compiled =
      put_in(
        runtime_safe_compiled_workflow_fixture(),
        ["tool_grants", Access.at(0), "approval_required"],
        true
      )

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "tool_approval_missing")
  end

  test "rejects high-impact compiled grants as non-executable" do
    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> put_in(["tool_grants", Access.at(0), "side_effect_class"], "admin")
      |> put_in(["tool_grants", Access.at(0), "approval_required"], true)
      |> update_node("execute_tools", &Map.put(&1, "side_effect_class", "admin"))

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "tool_side_effect_class_mismatch")
    refute inspect(issues) =~ "future_admin_customer_note_write"
  end

  test "rejects future approval examples when promoted to active compiled grants" do
    future_grant = future_approval_required_tool_grant_fixture()

    compiled =
      runtime_safe_compiled_workflow_fixture()
      |> Map.put("tool_grants", [future_grant])
      |> update_node("tool_orchestrator", &Map.put(&1, "tool_grant_ref", future_grant["id"]))
      |> update_node("execute_tools", fn node ->
        node
        |> Map.put("tool_grant_ref", future_grant["id"])
        |> Map.put("side_effect_class", future_grant["side_effect_class"])
      end)

    assert {:error, %CompileError{issues: issues}} = Compiler.compile(compiled)
    assert_issue(issues, "unknown_tool_ref")
    assert_issue(issues, "unknown_tool_grant_ref")
    refute inspect(issues) =~ "private"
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
