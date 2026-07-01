defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinitionTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry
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

  test "registry exposes computed app-managed schema refs" do
    refs = SchemaRegistry.app_managed_schema_refs()

    assert %{"items" => [planner_ref, answer_ref]} = refs
    assert planner_ref["name"] == "assistant_turn_plan"
    assert answer_ref["name"] == "assistant_answer"
    assert planner_ref["hash"] =~ ~r/^[a-f0-9]{64}$/
    assert answer_ref["hash"] =~ ~r/^[a-f0-9]{64}$/
    refute SchemaDefinition.placeholder_hash?(planner_ref["hash"])
    refute SchemaDefinition.placeholder_hash?(answer_ref["hash"])
  end

  test "registry resolves app-managed definitions from sidecar metadata" do
    sidecar = %{
      "schema_definitions" => [
        %{"source" => "app_managed", "name" => "assistant_turn_plan"},
        %{"source" => "app_managed", "name" => "assistant_answer"}
      ]
    }

    assert {:ok, [planner_definition, answer_definition]} =
             SchemaRegistry.definitions_from_sidecar(sidecar)

    assert planner_definition.name == "assistant_turn_plan"

    assert planner_definition.routeable_fields == [
             "turn_action",
             "evidence_gap",
             "capability_gap_category",
             "planner_stage_echo",
             "evidence_judgement",
             "query_revision.reason"
           ]

    assert answer_definition.name == "assistant_answer"
  end

  test "normalizes workflow-owned schema definitions" do
    schema = %{
      "type" => "object",
      "additionalProperties" => false,
      "properties" => %{"decision" => %{"type" => "string", "enum" => ["yes", "no"]}},
      "required" => ["decision"]
    }

    assert {:ok, definition} =
             SchemaDefinition.from_schema(%{
               "name" => "custom_router",
               "version" => "v1",
               "source" => "workflow_owned",
               "source_ref" => "workflow.schema.custom_router.v1",
               "dialect" => SchemaDefinition.dialect(),
               "strict" => true,
               "schema" => schema,
               "routeable_fields" => ["decision"],
               "audit_projection" => "custom_router_safe_metadata"
             })

    assert definition.name == "custom_router"
    assert definition.source == "workflow_owned"
    assert definition.routeable_fields == ["decision"]
    assert definition.hash == SchemaDefinition.hash_schema(schema)
  end

  test "rejects mismatched workflow-owned schema hashes" do
    assert {:error, :schema_hash_mismatch} =
             SchemaDefinition.from_schema(%{
               "name" => "custom_router",
               "version" => "v1",
               "source" => "workflow_owned",
               "source_ref" => "workflow.schema.custom_router.v1",
               "dialect" => SchemaDefinition.dialect(),
               "strict" => true,
               "hash" => String.duplicate("a", 64),
               "schema" => %{"type" => "object"}
             })
  end
end
