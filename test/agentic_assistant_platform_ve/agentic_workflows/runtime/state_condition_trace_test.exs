defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.StateConditionTraceTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Condition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace

  test "state resolves node output, validation, tool call, and workflow-state paths" do
    state =
      State.new(
        hard_limits: %{
          "max_llm_attempts_per_turn" => 7,
          "max_tool_rounds" => 3,
          "max_planner_attempts" => 3
        }
      )
      |> State.put_node_output("planner_initial", %{
        "turn_action" => "tool_assessment",
        "query_revision" => %{"reason" => "use_product_synonym"}
      })
      |> State.put_validation_status("final_answer", %{"status" => "strict_json_valid"})
      |> State.put_tool_calls("tool_orchestrator", %{"status" => "valid"})
      |> State.increment_tool_rounds()

    assert State.path_value(state, "planner_initial.output.turn_action") ==
             {:ok, "tool_assessment"}

    assert State.path_value(state, "planner_initial.output.query_revision.reason") ==
             {:ok, "use_product_synonym"}

    assert State.path_value(state, "final_answer.validation.status") ==
             {:ok, "strict_json_valid"}

    assert State.path_value(state, "tool_orchestrator.tool_calls.status") == {:ok, "valid"}
    assert State.path_value(state, "workflow_state.tool_rounds_used") == {:ok, 1}
    assert State.path_value(state, "workflow_state.tool_rounds_remaining") == {:ok, 2}
  end

  test "state drops unsafe node output instead of storing it" do
    state =
      State.new()
      |> State.put_node_output("planner_initial", %{"raw_prompt" => "private"})

    assert State.path_value(state, "planner_initial.output.raw_prompt") == {:error, :unknown_path}
  end

  test "condition evaluates supported predicates and groups" do
    state =
      State.new(hard_limits: %{"max_tool_rounds" => 3})
      |> State.put_node_output("planner_initial", %{"turn_action" => "answer_now"})

    assert Condition.evaluate(
             predicate("planner_initial.output.turn_action", "eq", "answer_now"),
             state
           ) ==
             {:ok, true}

    assert Condition.evaluate(
             predicate("planner_initial.output.turn_action", "neq", "answer_now"),
             state
           ) ==
             {:ok, false}

    assert Condition.evaluate(predicate("workflow_state.tool_rounds_remaining", "gt", 0), state) ==
             {:ok, true}

    grouped =
      Condition.from_normalized(%{
        kind: :all,
        conditions: [
          %{
            kind: :predicate,
            path: "planner_initial.output.turn_action",
            op: "eq",
            value: "answer_now"
          },
          %{kind: :predicate, path: "workflow_state.tool_rounds_remaining", op: "in", value: [3]}
        ]
      })

    assert Condition.evaluate(grouped, state) == {:ok, true}
  end

  test "condition returns safe errors for unknown paths and type mismatches" do
    state = State.new()

    assert {:error, %{code: "unknown_predicate_path"}} =
             Condition.evaluate(predicate("planner_initial.output.unknown", "eq", "x"), state)

    state = State.put_node_output(state, "planner_initial", %{"turn_action" => "answer_now"})

    assert {:error, %{code: "invalid_predicate_value"}} =
             Condition.evaluate(predicate("planner_initial.output.turn_action", "gt", 1), state)
  end

  test "trace keeps bounded safe metadata only" do
    trace =
      Trace.new(max_events: 2)
      |> Trace.add("node_enter", %{
        "workflow_key" => String.duplicate("a", 200),
        "node_id" => "planner_initial",
        "raw_prompt" => "private",
        "loop_counts" => %{"tool_rounds_used" => 1}
      })
      |> Trace.add("edge_selected", %{"edge_id" => "edge.planner_initial.fast_response"})
      |> Trace.add("terminal", %{"terminal_status" => "respond"})

    assert [%{"event" => "edge_selected"}, %{"event" => "terminal"}] = Trace.events(trace)
    refute inspect(Trace.metadata(trace)) =~ "private"
  end

  defp predicate(path, op, value) do
    Condition.from_normalized(%{kind: :predicate, path: path, op: op, value: value})
  end
end
