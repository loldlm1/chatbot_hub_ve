defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerParityTest do
  use ExUnit.Case, async: true

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace
  alias AgenticAssistantPlatformVe.Chat.Workflow

  setup do
    {:ok, workflow} = Compiler.compile(runtime_safe_compiled_workflow_fixture())
    %{workflow: workflow}
  end

  test "shadow runtime leaves the live chat workflow contract unchanged" do
    assert Workflow.normalize_contract("planned_answer") == "planned_tool_answer"
    assert Workflow.normalize_contract("planned_tool_answer") == "planned_tool_answer"
    assert Workflow.contracts() == ["planned_tool_answer"]
  end

  test "fast native answer reaches respond through graph trace", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{
                   "turn_action" => "answer_now",
                   "simple_answer_safe" => true
                 }
               }
             )

    assert result.terminal_node_id == "respond"
    assert "edge.planner_initial.fast_response" in edge_ids(result.trace)
    assert "edge.fast_response.respond" in edge_ids(result.trace)
  end

  test "clarification path reaches respond", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{"turn_action" => "needs_clarification"}
               }
             )

    assert result.terminal_node_id == "respond"
    assert "edge.planner_initial.clarify" in edge_ids(result.trace)
    assert "edge.clarify.respond" in edge_ids(result.trace)
  end

  test "tool assessment path reaches final answer and respond", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{"turn_action" => "tool_assessment"},
                 "planner_review" => %{"turn_action" => "final_answer"}
               },
               workflow_state_after_tools: %{"terminal_decision_required" => false}
             )

    assert result.terminal_node_id == "respond"
    assert "edge.planner_initial.tools" in edge_ids(result.trace)
    assert "edge.tools.execute" in edge_ids(result.trace)
    assert "edge.execute.planner_review" in edge_ids(result.trace)
    assert "edge.final.respond" in edge_ids(result.trace)
  end

  test "authorized catalog tool calls record safe trace metadata", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{"turn_action" => "tool_assessment"},
                 "planner_review" => %{"turn_action" => "final_answer"}
               },
               tool_calls: %{
                 "tool_orchestrator" => %{
                   "status" => "valid",
                   "calls" => [
                     %{
                       "tool" => "search_catalog",
                       "arguments" => %{"query" => "camisa", "limit" => 1}
                     }
                   ]
                 }
               },
               workflow_state_after_tools: %{"terminal_decision_required" => false}
             )

    assert result.terminal_node_id == "respond"

    metadata = Trace.metadata(result.trace)
    assert inspect(metadata) =~ "tool_authorization_status"
    assert inspect(metadata) =~ "search_catalog"
    refute inspect(metadata) =~ "camisa"
  end

  test "unauthorized tool calls fail before execute-tools success", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{"turn_action" => "tool_assessment"}
               },
               tool_calls: %{
                 "tool_orchestrator" => %{
                   "status" => "valid",
                   "calls" => [
                     %{"tool" => "checkout", "arguments" => %{"note" => "private"}}
                   ]
                 }
               }
             )

    assert result.terminal_node_id == "failed_public_safe"
    assert "edge.tools.failed" in edge_ids(result.trace)
    refute "edge.tools.execute" in selected_edge_ids(result.trace)

    metadata = Trace.metadata(result.trace)
    assert inspect(metadata) =~ "unknown_tool"
    refute inspect(metadata) =~ "private"
  end

  test "capability gap routes through final answer", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{
                   "turn_action" => "capability_gap",
                   "capability_gap_category" => "mutable_commerce"
                 }
               }
             )

    assert result.terminal_node_id == "respond"
    assert "edge.planner_initial.final" in edge_ids(result.trace)
    assert "edge.final.respond" in edge_ids(result.trace)
  end

  test "final schema exhaustion reaches public-safe failure terminal", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{"turn_action" => "final_answer"}
               },
               final_answer_validation: %{"status" => "schema_failure_exhausted"}
             )

    assert result.terminal_node_id == "failed_public_safe"
    assert "edge.final.failed" in edge_ids(result.trace)
  end

  test "invalid tool call status fails safely", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{"turn_action" => "tool_assessment"}
               },
               tool_calls: %{"tool_orchestrator" => %{"status" => "invalid"}}
             )

    assert result.terminal_node_id == "failed_public_safe"
    assert "edge.tools.failed" in edge_ids(result.trace)
    refute "edge.tools.execute" in selected_edge_ids(result.trace)
  end

  test "trace stays payload-safe for shadow parity", %{workflow: workflow} do
    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(workflow,
               planner_decisions: %{
                 "planner_initial" => %{
                   "turn_action" => "answer_now",
                   "raw_prompt" => "private"
                 }
               }
             )

    metadata = Trace.metadata(result.trace)
    refute inspect(metadata) =~ "private"
  end

  defp edge_ids(trace) do
    trace
    |> Trace.events()
    |> Enum.map(& &1["edge_id"])
    |> Enum.reject(&is_nil/1)
  end

  defp selected_edge_ids(trace) do
    trace
    |> Trace.events()
    |> Enum.filter(&(&1["event"] == "edge_selected"))
    |> Enum.map(& &1["edge_id"])
    |> Enum.reject(&is_nil/1)
  end
end
