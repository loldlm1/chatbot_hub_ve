defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidatorTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation

  setup do
    {:ok, planner_definition} =
      SchemaDefinition.from_response_format(PlannerDecision.response_format(),
        source_ref: "AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0"
      )

    {:ok, answer_definition} =
      SchemaDefinition.from_response_format(RecommendationPresentation.response_format(),
        source_ref: "AgenticAssistantPlatformVe.Chat.RecommendationPresentation.response_format/0"
      )

    %{planner_definition: planner_definition, answer_definition: answer_definition}
  end

  test "validates decoded planner output", %{planner_definition: definition} do
    assert {:ok, validated} = SchemaValidator.validate_decoded(definition, valid_planner_output())
    assert validated["turn_action"] == "tool_assessment"
  end

  test "validates JSON final-answer output", %{answer_definition: definition} do
    payload =
      Jason.encode!(%{
        "answer_text" => "Tenemos opciones disponibles.",
        "card_mode" => "recommended",
        "selected_products" => [%{"external_id" => "p_1", "sku" => nil}]
      })

    assert {:ok, validated} = SchemaValidator.validate_json(definition, payload)
    assert validated["card_mode"] == "recommended"
  end

  test "returns safe enum mismatch issues", %{planner_definition: definition} do
    invalid = Map.put(valid_planner_output(), "turn_action", "delete_order")

    assert {:error, [issue | _issues]} = SchemaValidator.validate_decoded(definition, invalid)
    assert issue.code == "enum_mismatch"
    assert issue.path == "#/turn_action"
    refute inspect(issue) =~ "delete_order"
  end

  test "returns safe missing required field issues", %{planner_definition: definition} do
    invalid = Map.delete(valid_planner_output(), "turn_action")

    assert {:error, issues} = SchemaValidator.validate_decoded(definition, invalid)
    assert Enum.any?(issues, &(&1.code == "missing_required_fields"))
    refute inspect(issues) =~ "tool_assessment"
  end

  test "returns safe additional property issues", %{planner_definition: definition} do
    invalid = Map.put(valid_planner_output(), "raw_prompt", "private")

    assert {:error, issues} = SchemaValidator.validate_decoded(definition, invalid)
    assert Enum.any?(issues, &(&1.code == "additional_properties"))
    refute inspect(issues) =~ "private"
  end

  test "rejects invalid JSON and invalid roots", %{planner_definition: definition} do
    assert {:error, [%{code: "invalid_json"}]} = SchemaValidator.validate_json(definition, "{")

    assert {:error, [%{code: "invalid_json_root"}]} =
             SchemaValidator.validate_decoded(definition, [])
  end

  test "returns safe invalid-shape issues for wrong field types", %{answer_definition: definition} do
    invalid = %{
      "answer_text" => "Tenemos opciones disponibles.",
      "card_mode" => "recommended",
      "selected_products" => %{"raw_provider_payload" => "private"}
    }

    assert {:error, issues} = SchemaValidator.validate_decoded(definition, invalid)
    assert Enum.any?(issues, &(&1.code in ["type_mismatch", "invalid_shape"]))
    refute inspect(issues) =~ "private"
  end

  test "handles provider refusal and incomplete responses without raw payloads", %{
    planner_definition: definition
  } do
    assert {:error, [%{code: "provider_refusal"}]} =
             SchemaValidator.validate_payload(definition, {:refusal, %{"raw" => "secret"}})

    assert {:error, [%{code: "incomplete_response"}]} =
             SchemaValidator.validate_payload(definition, {:incomplete, %{"raw" => "secret"}})
  end

  test "rejects unsupported workflow schema keywords" do
    schema = %{
      "type" => "object",
      "oneOf" => [
        %{"required" => ["name"]}
      ]
    }

    assert {:error, [%{code: "unsupported_schema_keyword", path: "#/oneOf"}]} =
             SchemaValidator.validate_schema(schema)
  end

  defp valid_planner_output do
    %{
      "turn_action" => "tool_assessment",
      "catalog_intent" => "product_discovery",
      "normalized_query" => "zapatos",
      "current_intent" => "buscar zapatos",
      "follow_up_reference" => "",
      "context_layers_used" => [],
      "answer_text" => "",
      "tool_objective" => "buscar productos relevantes",
      "evidence_gap" => "catalog_needed",
      "capability_gap_category" => "none",
      "planner_stage_echo" => "initial_plan",
      "tool_activity_text" => "Buscando opciones",
      "evidence_judgement" => "not_applicable",
      "query_revision" => %{"reason" => "none", "revised_query" => ""},
      "evidence_fit_reason" => ""
    }
  end
end
