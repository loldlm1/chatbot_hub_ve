defmodule ChatbotHubVe.Chat.PlannerDecisionTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.PlannerDecision
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response

  test "planner schema is a compact turn-action contract" do
    schema = PlannerDecision.response_format() |> get_in(["json_schema", "schema"])
    properties = schema["properties"]

    assert schema["required"] == [
             "turn_action",
             "catalog_intent",
             "normalized_query",
             "answer_text",
             "memory_patch"
           ]

    assert get_in(properties, ["turn_action", "description"]) =~ "unica fuente de verdad"
    assert get_in(properties, ["turn_action", "description"]) =~ "tool_round_limit_reached=true"

    assert get_in(properties, ["turn_action", "enum"]) == [
             "answer_now",
             "needs_clarification",
             "tool_assessment",
             "final_answer"
           ]

    refute get_in(properties, ["turn_action", "description"]) =~ "needs_final_answer"
    assert get_in(properties, ["catalog_intent", "description"]) =~ "No define filtros"
    assert get_in(properties, ["normalized_query", "description"]) =~ "tool_assessment"
    assert get_in(properties, ["answer_text", "description"]) =~ "answer_now"

    refute Map.has_key?(properties, "completion_mode")
    refute Map.has_key?(properties, "needs_tools")
    refute Map.has_key?(properties, "needs_clarification")
    refute Map.has_key?(properties, "tool_plan")
    refute Map.has_key?(properties, "price_filter")
    refute Map.has_key?(properties, "ranking_strategy")
    refute Map.has_key?(properties, "required_evidence")
    refute Map.has_key?(properties, "recommended_final_effort")
  end

  test "accepts tool assessment and derives backend routing fields" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "regalo util para casa",
        "answer_text" => "",
        "memory_patch" => %{}
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.turn_action == "tool_assessment"
    assert decision.completion_mode == "needs_evidence"
    assert decision.needs_tools
    refute decision.needs_clarification
    refute Map.has_key?(decision, :tool_plan)
    refute Map.has_key?(decision, :price_filter)
    refute Map.has_key?(decision, :ranking_strategy)
    refute Map.has_key?(decision, :required_evidence)
    refute Map.has_key?(decision, :recommended_final_effort)
    assert decision.normalized_query == "regalo util para casa"
  end

  test "accepts answer_now with visible text" do
    response =
      response(%{
        "turn_action" => "answer_now",
        "catalog_intent" => "none",
        "normalized_query" => "",
        "answer_text" => "Hola, claro. Estoy aqui para ayudarte.",
        "memory_patch" => %{}
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "answer_now"
    assert decision.simple_answer_text == "Hola, claro. Estoy aqui para ayudarte."
    assert decision.catalog_intent == "none"
    refute decision.needs_tools
  end

  test "accepts final answer and derives backend routing fields" do
    response =
      response(%{
        "turn_action" => "final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => "",
        "memory_patch" => %{}
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.turn_action == "final_answer"
    assert decision.completion_mode == "needs_evidence"
    refute decision.needs_tools
    refute decision.needs_clarification
  end

  test "normalizes legacy needs_final_answer without emitting it in the active schema" do
    response =
      response(%{
        "turn_action" => "needs_final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => "",
        "memory_patch" => %{}
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.turn_action == "final_answer"
    assert PlannerDecision.turn_action(%{turn_action: "needs_final_answer"}) == "final_answer"
  end

  test "accepts clarification with visible text" do
    response =
      response(%{
        "turn_action" => "needs_clarification",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "",
        "answer_text" => "Confirmame si el monto esta en USD o bolivares.",
        "memory_patch" => %{}
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "needs_clarification"
    assert decision.clarification_question == "Confirmame si el monto esta en USD o bolivares."
    assert decision.needs_clarification
    refute decision.needs_tools
  end

  test "accepts planner-authored semantic memory patch" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "regalo util para casa",
        "answer_text" => "",
        "memory_patch" => %{
          "active_intent" => "regalo util para casa",
          "known_constraints" => ["util", "para casa"],
          "conversation_goal" => "elegir una recomendacion practica"
        }
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.memory_patch_status == "accepted"
    assert decision.memory_patch["active_intent"] == "regalo util para casa"
    assert "util" in decision.memory_patch["known_constraints"]
  end

  test "requires a normalized query for tool assessment" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "",
        "answer_text" => "",
        "memory_patch" => %{}
      })

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "query_required"}
  end

  test "requires visible text for immediate answers and clarifications" do
    for turn_action <- ["answer_now", "needs_clarification"] do
      response =
        response(%{
          "turn_action" => turn_action,
          "catalog_intent" => "none",
          "normalized_query" => "",
          "answer_text" => "",
          "memory_patch" => %{}
        })

      assert {:error, %Error{type: :invalid_response} = error} =
               PlannerDecision.from_response(response)

      assert error.metadata == %{"contract_failure" => "answer_text_required"}
    end
  end

  test "rejects wrapped planner JSON and records safe invalid JSON diagnostics" do
    content = """
    El plan es este para user@example.com:

    ```json
    #{Jason.encode!(%{"turn_action" => "answer_now", "catalog_intent" => "none"})}
    ```
    """

    response = %Response{
      content: content,
      provider: "mock",
      model: "fake:test"
    }

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata["contract_failure"] == "invalid_json"
    assert error.metadata["planner_output_length"] == String.length(content)

    assert error.metadata["planner_output_sha256"] ==
             :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

    assert error.metadata["planner_output_excerpt_redacted"] =~ "[EMAIL]"
    refute error.metadata["planner_output_excerpt_redacted"] =~ "user@example.com"
    assert is_integer(error.metadata["json_error_position"])
  end

  defp response(content) do
    %Response{content: Jason.encode!(content), provider: "mock", model: "fake:test"}
  end
end
