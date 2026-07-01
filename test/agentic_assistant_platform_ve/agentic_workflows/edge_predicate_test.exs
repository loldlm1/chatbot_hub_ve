defmodule AgenticAssistantPlatformVe.AgenticWorkflows.EdgePredicateTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.EdgePredicate
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry

  test "normalizes nested structured conditions" do
    condition = %{
      "all" => [
        %{"path" => "planner_initial.output.turn_action", "op" => "eq", "value" => "answer_now"},
        %{"path" => "workflow_state.tool_rounds_remaining", "op" => "gt", "value" => 0}
      ]
    }

    assert {:ok, %{kind: :all, conditions: conditions}} = EdgePredicate.normalize(condition)
    assert length(conditions) == 2
  end

  test "rejects arbitrary expression strings" do
    assert {:error, [%{code: "invalid_edge_predicate"}]} =
             EdgePredicate.normalize("planner.turn_action == 'answer_now'")
  end

  test "validates current compiled fixture predicates" do
    compiled = fixture_json!("planned_tool_answer.compiled.example.json")

    assert :ok = EdgePredicate.validate_edges(compiled, SchemaRegistry.app_managed_definitions())
  end

  test "rejects unknown predicate node ids" do
    assert {:error, [%{code: "unknown_predicate_path"}]} =
             EdgePredicate.validate_condition(
               %{"path" => "missing.output.turn_action", "op" => "eq", "value" => "answer_now"},
               planner_nodes(),
               SchemaRegistry.app_managed_definitions()
             )
  end

  test "rejects unknown schema output fields" do
    assert {:error, [%{code: "unknown_predicate_path"}]} =
             EdgePredicate.validate_condition(
               %{"path" => "planner_initial.output.unknown", "op" => "eq", "value" => "x"},
               planner_nodes(),
               SchemaRegistry.app_managed_definitions()
             )
  end

  test "rejects impossible enum values" do
    assert {:error, [%{code: "invalid_predicate_value"}]} =
             EdgePredicate.validate_condition(
               %{
                 "path" => "planner_initial.output.turn_action",
                 "op" => "eq",
                 "value" => "delete_order"
               },
               planner_nodes(),
               SchemaRegistry.app_managed_definitions()
             )
  end

  test "rejects numeric operators for string fields" do
    assert {:error, [%{code: "invalid_predicate_operator"}]} =
             EdgePredicate.validate_condition(
               %{
                 "path" => "planner_initial.output.turn_action",
                 "op" => "gt",
                 "value" => 1
               },
               planner_nodes(),
               SchemaRegistry.app_managed_definitions()
             )
  end

  test "accepts known workflow state predicates" do
    assert :ok =
             EdgePredicate.validate_condition(
               %{"path" => "workflow_state.tool_rounds_used", "op" => "lt", "value" => 3},
               planner_nodes(),
               SchemaRegistry.app_managed_definitions()
             )
  end

  defp planner_nodes do
    [
      %{
        "id" => "planner_initial",
        "kind" => "agent",
        "agent_type" => "json",
        "schema_ref" => "assistant_turn_plan"
      }
    ]
  end

  defp fixture_json!(filename) do
    Path.expand("../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
    |> File.read!()
    |> Jason.decode!()
  end
end
