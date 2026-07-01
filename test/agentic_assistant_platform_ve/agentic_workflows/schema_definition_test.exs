defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinitionTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation

  test "normalizes planner response format into a schema definition" do
    assert {:ok, definition} =
             SchemaDefinition.from_response_format(PlannerDecision.response_format(),
               source_ref: "AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0",
               routeable_fields: ["turn_action"],
               audit_projection: "planner_safe_metadata"
             )

    assert definition.name == "assistant_turn_plan"
    assert definition.version == "current"
    assert definition.source == "app_managed"
    assert definition.strict == true
    assert definition.dialect == "https://json-schema.org/draft/2020-12/schema"
    assert definition.routeable_fields == ["turn_action"]
    assert definition.audit_projection == "planner_safe_metadata"
    assert definition.hash =~ ~r/^[a-f0-9]{64}$/

    assert get_in(definition.schema, ["properties", "turn_action", "enum"]) == [
             "answer_now",
             "needs_clarification",
             "tool_assessment",
             "final_answer",
             "capability_gap"
           ]
  end

  test "normalizes final answer response format into a schema definition" do
    assert {:ok, definition} =
             SchemaDefinition.from_response_format(RecommendationPresentation.response_format(),
               source_ref:
                 "AgenticAssistantPlatformVe.Chat.RecommendationPresentation.response_format/0"
             )

    assert definition.name == "assistant_answer"
    assert definition.strict == true

    assert get_in(definition.schema, ["properties", "card_mode", "enum"]) == [
             "none",
             "related",
             "recommended"
           ]
  end

  test "schema hashes are stable across map ordering" do
    schema_a = %{
      "type" => "object",
      "required" => ["name"],
      "properties" => %{"name" => %{"type" => "string"}}
    }

    schema_b = %{
      "properties" => %{"name" => %{"type" => "string"}},
      "required" => ["name"],
      "type" => "object"
    }

    assert SchemaDefinition.canonical_json(schema_a) == SchemaDefinition.canonical_json(schema_b)
    assert SchemaDefinition.hash_schema(schema_a) == SchemaDefinition.hash_schema(schema_b)
  end

  test "detects placeholder hashes" do
    assert SchemaDefinition.placeholder_hash?("placeholder-until-compiler-implementation")
    assert SchemaDefinition.placeholder_hash?(" placeholder ")
    refute SchemaDefinition.placeholder_hash?(String.duplicate("a", 64))
  end
end
