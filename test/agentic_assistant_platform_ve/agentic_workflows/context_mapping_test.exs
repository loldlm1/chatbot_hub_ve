defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ContextMappingTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ContextMapping
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry

  test "validates current compiled fixture context mappings" do
    compiled = fixture_json!("planned_tool_answer.compiled.example.json")

    assert :ok =
             ContextMapping.validate_mappings(compiled, SchemaRegistry.app_managed_definitions())
  end

  test "accepts compiled workflows without mappings as empty mapping sets" do
    assert :ok =
             ContextMapping.validate_mappings(
               %{"nodes" => planner_nodes()},
               SchemaRegistry.app_managed_definitions()
             )
  end

  test "rejects unknown producer paths" do
    workflow = workflow_with_mapping(%{"from" => "planner_initial.output.unknown"})

    assert {:error, [%{code: "invalid_context_mapping"}]} =
             ContextMapping.validate_mappings(workflow, SchemaRegistry.app_managed_definitions())
  end

  test "rejects type mismatches" do
    workflow = workflow_with_mapping(%{"expected_type" => "object"})

    assert {:error, [%{code: "invalid_context_mapping"}]} =
             ContextMapping.validate_mappings(workflow, SchemaRegistry.app_managed_definitions())
  end

  test "rejects missing consumer nodes" do
    workflow = workflow_with_mapping(%{"to" => "missing_consumer"})

    assert {:error, [%{code: "invalid_context_mapping"}]} =
             ContextMapping.validate_mappings(workflow, SchemaRegistry.app_managed_definitions())
  end

  test "rejects unsafe mapping metadata" do
    workflow = workflow_with_mapping(%{"raw_prompt" => "never persist this"})

    assert {:error, [%{code: "invalid_context_mapping"}]} =
             ContextMapping.validate_mappings(workflow, SchemaRegistry.app_managed_definitions())
  end

  defp workflow_with_mapping(overrides) do
    %{
      "nodes" => planner_nodes(),
      "context_mappings" => [
        Map.merge(
          %{
            "id" => "mapping.planner_initial.tool_objective",
            "from" => "planner_initial.output.tool_objective",
            "to" => "tool_orchestrator",
            "input" => "tool_objective",
            "expected_type" => "string",
            "required" => true,
            "audit_projection" => "planner_safe_metadata"
          },
          overrides
        )
      ]
    }
  end

  defp planner_nodes do
    [
      %{
        "id" => "planner_initial",
        "kind" => "agent",
        "agent_type" => "json",
        "schema_ref" => "assistant_turn_plan"
      },
      %{
        "id" => "tool_orchestrator",
        "kind" => "agent",
        "agent_type" => "tools",
        "tool_grant_ref" => "grant.storefront_catalog_read_only"
      }
    ]
  end

  defp fixture_json!(filename) do
    Path.expand("../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
    |> File.read!()
    |> Jason.decode!()
  end
end
