defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.EngineTest do
  use ExUnit.Case, async: true

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Engine
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace

  setup do
    {:ok, workflow} = Compiler.compile(runtime_safe_compiled_workflow_fixture())
    %{workflow: workflow}
  end

  test "walks fast-response path to respond terminal", %{workflow: workflow} do
    handlers = %{
      "assemble_context" => fn node, state, _context ->
        {:ok, State.put_operation_output(state, node.id, %{"safe_context_metadata" => %{}})}
      end,
      "planner_initial" => fn _node, state, _context ->
        state =
          state
          |> State.increment_llm_attempts()
          |> State.increment_planner_attempts()
          |> State.put_node_output("planner_initial", %{"turn_action" => "answer_now"})
          |> State.put_validation_status("planner_initial", %{"simple_answer_safe" => true})

        {:ok, state, %{"safe_status" => "planned"}}
      end
    }

    assert {:ok, result} = Engine.run(workflow, State.from_compiled_workflow(workflow), handlers)

    assert result.terminal_node_id == "respond"

    assert result.trace
           |> Trace.events()
           |> Enum.any?(&(&1["edge_id"] == "edge.planner_initial.fast_response"))
  end

  test "walks tool-assessment path with simulated handlers", %{workflow: workflow} do
    handlers = %{
      "assemble_context" => fn node, state, _context ->
        {:ok, State.put_operation_output(state, node.id, %{"safe_context_metadata" => %{}})}
      end,
      "planner_initial" => fn _node, state, _context ->
        state =
          state
          |> State.increment_llm_attempts()
          |> State.increment_planner_attempts()
          |> State.put_node_output("planner_initial", %{"turn_action" => "tool_assessment"})

        {:ok, state}
      end,
      "tool_orchestrator" => fn _node, state, _context ->
        {:ok, State.put_tool_calls(state, "tool_orchestrator", %{"status" => "valid"})}
      end,
      "execute_tools" => fn node, state, _context ->
        state =
          state
          |> State.increment_tool_rounds()
          |> State.put_operation_output(node.id, %{"safe_tool_metadata" => %{}})
          |> State.put_workflow_state(%{"terminal_decision_required" => false})

        {:ok, state}
      end,
      "planner_review" => fn _node, state, _context ->
        state =
          state
          |> State.increment_llm_attempts()
          |> State.increment_planner_attempts()
          |> State.put_node_output("planner_review", %{"turn_action" => "final_answer"})

        {:ok, state}
      end,
      "final_answer" => fn _node, state, _context ->
        state =
          state
          |> State.increment_llm_attempts()
          |> State.put_validation_status("final_answer", %{"status" => "strict_json_valid"})

        {:ok, state}
      end
    }

    assert {:ok, result} = Engine.run(workflow, State.from_compiled_workflow(workflow), handlers)
    assert result.terminal_node_id == "respond"

    edge_ids =
      result.trace
      |> Trace.events()
      |> Enum.map(& &1["edge_id"])

    assert "edge.planner_initial.tools" in edge_ids
    assert "edge.execute.planner_review" in edge_ids
    assert "edge.final.respond" in edge_ids
  end

  test "fails closed on ambiguous routing", %{workflow: workflow} do
    duplicate_edge =
      workflow.edges
      |> Enum.find(&(&1.id == "edge.planner_initial.fast_response"))
      |> Map.put(:id, "edge.planner_initial.fast_response_duplicate")

    workflow = %{workflow | edges: [duplicate_edge | workflow.edges]}

    handlers = %{
      "assemble_context" => fn _node, state, _context -> {:ok, state} end,
      "planner_initial" => fn _node, state, _context ->
        state =
          state
          |> State.put_node_output("planner_initial", %{"turn_action" => "answer_now"})
          |> State.put_validation_status("planner_initial", %{"simple_answer_safe" => true})

        {:ok, state}
      end
    }

    assert {:error, %{reason: %{code: "ambiguous_route"}}} =
             Engine.run(workflow, State.from_compiled_workflow(workflow), handlers)
  end

  test "fails closed when a handler exceeds hard limits", %{workflow: workflow} do
    handlers = %{
      "assemble_context" => fn _node, state, _context -> {:ok, state} end,
      "planner_initial" => fn _node, state, _context ->
        {:ok, State.increment_llm_attempts(state, 99)}
      end
    }

    assert {:error, %{reason: %{code: "llm_attempt_limit"}}} =
             Engine.run(workflow, State.from_compiled_workflow(workflow), handlers)
  end

  test "fails closed when a route has no matching edge", %{workflow: workflow} do
    handlers = %{
      "assemble_context" => fn _node, state, _context -> {:ok, state} end,
      "planner_initial" => fn _node, state, _context ->
        state =
          state
          |> State.put_node_output("planner_initial", %{"turn_action" => "answer_now"})
          |> State.put_validation_status("planner_initial", %{"simple_answer_safe" => false})

        {:ok, state}
      end
    }

    assert {:error, %{reason: %{code: "missing_route"}}} =
             Engine.run(workflow, State.from_compiled_workflow(workflow), handlers)
  end
end
