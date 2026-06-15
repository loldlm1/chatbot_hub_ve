defmodule AgenticAssistantPlatformVe.Chat.PlannerDecisionTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response

  test "planner schema is a compact turn-action contract" do
    schema = PlannerDecision.response_format() |> get_in(["json_schema", "schema"])
    properties = schema["properties"]

    assert schema["required"] == [
             "turn_action",
             "catalog_intent",
             "normalized_query",
             "current_intent",
             "follow_up_reference",
             "context_layers_used",
             "answer_text",
             "tool_objective",
             "evidence_gap",
             "capability_gap_category",
             "planner_stage_echo",
             "tool_activity_text",
             "evidence_judgement",
             "query_revision",
             "evidence_fit_reason"
           ]

    assert get_in(properties, ["turn_action", "description"]) =~ "unica fuente de verdad"
    assert get_in(properties, ["turn_action", "description"]) =~ "tool_round_limit_reached=true"

    assert get_in(properties, ["turn_action", "enum"]) == [
             "answer_now",
             "needs_clarification",
             "tool_assessment",
             "final_answer",
             "capability_gap"
           ]

    refute get_in(properties, ["turn_action", "description"]) =~ "needs_final_answer"
    assert get_in(properties, ["catalog_intent", "description"]) =~ "No define filtros"
    assert get_in(properties, ["normalized_query", "description"]) =~ "tool_assessment"
    assert get_in(properties, ["current_intent", "description"]) =~ "no persistente"
    assert get_in(properties, ["follow_up_reference", "description"]) =~ "lista"
    assert get_in(properties, ["context_layers_used", "description"]) =~ "read-only"
    assert get_in(properties, ["answer_text", "description"]) =~ "answer_now"
    assert get_in(properties, ["tool_objective", "description"]) =~ "nombres de herramientas"
    assert get_in(properties, ["tool_objective", "description"]) =~ "capability_gap"
    assert get_in(properties, ["capability_gap_category", "description"]) =~ "Categoria segura"

    assert get_in(properties, ["planner_stage_echo", "enum"]) == [
             "initial_plan",
             "evidence_review",
             "terminal_decision"
           ]

    assert get_in(properties, ["tool_activity_text", "description"]) =~ "progreso transitorio"

    assert get_in(properties, ["evidence_judgement", "enum"]) == [
             "not_applicable",
             "answer_ready",
             "query_too_broad",
             "query_mismatch",
             "weak_match",
             "needs_refinement",
             "needs_clarification",
             "insufficient",
             "round_limit_reached"
           ]

    assert get_in(properties, ["query_revision", "required"]) == ["reason", "revised_query"]

    assert get_in(properties, ["evidence_gap", "enum"]) == [
             "none",
             "catalog_needed",
             "price_or_stock_needed",
             "compatibility_needed",
             "policy_needed",
             "weak_evidence",
             "round_limit_reached"
           ]

    refute Map.has_key?(properties, "completion_mode")
    refute Map.has_key?(properties, "needs_tools")
    refute Map.has_key?(properties, "needs_clarification")
    refute Map.has_key?(properties, "tool_plan")
    refute Map.has_key?(properties, "price_filter")
    refute Map.has_key?(properties, "ranking_strategy")
    refute Map.has_key?(properties, "required_evidence")
    refute Map.has_key?(properties, "recommended_final_effort")
    refute Map.has_key?(properties, "memory_patch")
  end

  test "accepts tool assessment and derives backend routing fields" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "regalo util para casa",
        "answer_text" => "",
        "tool_objective" => "buscar regalos utiles para casa",
        "evidence_gap" => "catalog_needed"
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
    assert decision.current_intent == "regalo util para casa"
    assert decision.follow_up_reference == ""
    assert decision.context_layers_used == []
    assert decision.tool_objective == "buscar regalos utiles para casa"
    assert decision.evidence_gap == "catalog_needed"
    assert decision.evidence_judgement == "not_applicable"
    assert decision.query_revision == %{"reason" => "none", "revised_query" => ""}
  end

  test "accepts stage echo, evidence judgement, query revision, and safe activity text" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "limpiador sanitario",
        "answer_text" => "",
        "tool_objective" => "buscar limpiador sanitario",
        "evidence_gap" => "weak_evidence",
        "planner_stage_echo" => "evidence_review",
        "tool_activity_text" =>
          "Voy a revisar opciones para ana@example.com con token aapv_wgt_abc123XYZ " <>
            String.duplicate("ahora ", 40),
        "evidence_judgement" => "needs_refinement",
        "query_revision" => %{
          "reason" => "more_specific_user_intent",
          "revised_query" => "limpiador sanitario para poceta"
        },
        "evidence_fit_reason" => "La evidencia anterior era demasiado amplia."
      })

    assert {:ok, decision} =
             PlannerDecision.from_response(response,
               planner_stage: "evidence_review",
               allowed_next_actions: ["final_answer", "needs_clarification", "tool_assessment"]
             )

    assert decision.planner_stage_echo == "evidence_review"
    assert decision.evidence_judgement == "needs_refinement"
    assert decision.query_revision["reason"] == "more_specific_user_intent"
    assert decision.query_revision["revised_query"] == "limpiador sanitario para poceta"
    assert decision.evidence_fit_reason == "La evidencia anterior era demasiado amplia."
    assert String.length(decision.tool_activity_text) <= 140
    assert decision.tool_activity_text =~ "[EMAIL]"
    assert decision.tool_activity_text =~ "[TOKEN]"
    refute decision.tool_activity_text =~ "ana@example.com"
    refute decision.tool_activity_text =~ "aapv_wgt_abc123XYZ"
  end

  test "derives new planner fields for legacy fake provider responses" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "regalo util para casa",
        "answer_text" => ""
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.tool_objective == "regalo util para casa"
    assert decision.evidence_gap == "catalog_needed"
  end

  test "requires tool objective for explicit tool assessment contracts" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "regalo util",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "catalog_needed"
      })

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "tool_objective_required"}
  end

  test "bounds and redacts tool objectives" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "regalo util",
        "answer_text" => "",
        "tool_objective" =>
          "buscar regalo para ana@example.com con token aapv_wgt_abc123XYZ " <>
            String.duplicate("muy util ", 80),
        "evidence_gap" => "catalog_needed"
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert String.length(decision.tool_objective) <= 240
    assert decision.tool_objective =~ "[EMAIL]"
    assert decision.tool_objective =~ "[TOKEN]"
    refute decision.tool_objective =~ "ana@example.com"
    refute decision.tool_objective =~ "aapv_wgt_abc123XYZ"
  end

  test "rejects explicit evidence gaps outside the bounded set" do
    response =
      response(%{
        "turn_action" => "final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "invent_new_policy"
      })

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "invalid_evidence_gap"}
  end

  test "rejects invalid planner stage, evidence judgement, and query revision enums" do
    invalid_stage =
      response(%{
        "turn_action" => "final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "none",
        "planner_stage_echo" => "invented"
      })

    assert {:error, %Error{metadata: %{"contract_failure" => "invalid_planner_stage_echo"}}} =
             PlannerDecision.from_response(invalid_stage)

    invalid_judgement =
      response(%{
        "turn_action" => "final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "none",
        "evidence_judgement" => "invented"
      })

    assert {:error, %Error{metadata: %{"contract_failure" => "invalid_evidence_judgement"}}} =
             PlannerDecision.from_response(invalid_judgement)

    invalid_revision =
      response(%{
        "turn_action" => "final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "none",
        "query_revision" => %{"reason" => "invented", "revised_query" => ""}
      })

    assert {:error, %Error{metadata: %{"contract_failure" => "invalid_query_revision"}}} =
             PlannerDecision.from_response(invalid_revision)
  end

  test "validates turn actions against the server-owned planner stage" do
    mismatched_stage =
      response(%{
        "turn_action" => "answer_now",
        "catalog_intent" => "none",
        "normalized_query" => "",
        "answer_text" => "Hola.",
        "tool_objective" => "",
        "evidence_gap" => "none",
        "planner_stage_echo" => "evidence_review"
      })

    assert {:error, %Error{metadata: %{"contract_failure" => "planner_stage_echo_mismatch"}}} =
             PlannerDecision.from_response(mismatched_stage, planner_stage: "initial_plan")

    terminal_tool =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => "",
        "tool_objective" => "buscar martillo reforzado",
        "evidence_gap" => "catalog_needed"
      })

    assert {:error, %Error{metadata: %{"contract_failure" => "planner_stage_action_forbidden"}}} =
             PlannerDecision.from_response(terminal_tool, planner_stage: "terminal_decision")

    capability_gap =
      response(%{
        "turn_action" => "capability_gap",
        "catalog_intent" => "other",
        "normalized_query" => "agregalo al carrito",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "none",
        "capability_gap_category" => "mutable_commerce",
        "planner_stage_echo" => "initial_plan"
      })

    assert {:error, %Error{metadata: %{"contract_failure" => "planner_stage_action_forbidden"}}} =
             PlannerDecision.from_response(capability_gap,
               planner_stage: "initial_plan",
               allowed_next_actions: ["answer_now", "needs_clarification", "tool_assessment"]
             )

    assert {:ok, decision} =
             PlannerDecision.from_response(capability_gap,
               planner_stage: "initial_plan",
               allowed_next_actions: [
                 "answer_now",
                 "needs_clarification",
                 "tool_assessment",
                 "capability_gap"
               ]
             )

    assert decision.turn_action == "capability_gap"
    assert decision.capability_gap_category == "mutable_commerce"
    assert decision.tool_objective == ""

    initial_final =
      response(%{
        "turn_action" => "final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "none"
      })

    assert {:error, %Error{metadata: %{"contract_failure" => "planner_stage_action_forbidden"}}} =
             PlannerDecision.from_response(initial_final, planner_stage: "initial_plan")

    assert {:ok, decision} =
             PlannerDecision.from_response(initial_final,
               planner_stage: "initial_plan",
               allowed_next_actions: ["answer_now", "needs_clarification", "tool_assessment"],
               allow_initial_final_answer?: true
             )

    assert decision.turn_action == "final_answer"
  end

  test "allows noisy initial-plan refinement judgement without revised query" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "limpiador",
        "answer_text" => "",
        "tool_objective" => "buscar limpiador",
        "evidence_gap" => "catalog_needed",
        "planner_stage_echo" => "initial_plan",
        "evidence_judgement" => "needs_refinement",
        "query_revision" => %{"reason" => "more_specific_user_intent", "revised_query" => ""}
      })

    assert {:ok, decision} =
             PlannerDecision.from_response(response,
               planner_stage: "initial_plan",
               allowed_next_actions: ["answer_now", "needs_clarification", "tool_assessment"]
             )

    assert decision.turn_action == "tool_assessment"
    assert decision.normalized_query == "limpiador"

    assert decision.query_revision == %{
             "reason" => "more_specific_user_intent",
             "revised_query" => ""
           }
  end

  test "requires revised query for evidence-review refinement or tool reassessment" do
    refinement =
      response(%{
        "turn_action" => "final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "limpiador",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "weak_evidence",
        "evidence_judgement" => "needs_refinement",
        "query_revision" => %{"reason" => "more_specific_user_intent", "revised_query" => ""}
      })

    assert {:error, %Error{metadata: %{"contract_failure" => "query_revision_required"}}} =
             PlannerDecision.from_response(refinement, planner_stage: "evidence_review")
  end

  test "accepts answer_now with visible text" do
    response =
      response(%{
        "turn_action" => "answer_now",
        "catalog_intent" => "none",
        "normalized_query" => "",
        "answer_text" => "Hola, claro. Estoy aqui para ayudarte."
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
        "answer_text" => ""
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.turn_action == "final_answer"
    assert decision.completion_mode == "needs_evidence"
    refute decision.needs_tools
    refute decision.needs_clarification
  end

  test "accepts capability gap and derives backend routing fields" do
    response =
      response(%{
        "turn_action" => "capability_gap",
        "catalog_intent" => "other",
        "normalized_query" => "agregalo al carrito",
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "none",
        "capability_gap_category" => "mutable_commerce"
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.turn_action == "capability_gap"
    assert decision.completion_mode == "needs_evidence"
    refute decision.needs_tools
    refute decision.needs_clarification
    assert decision.capability_gap_category == "mutable_commerce"

    assert PlannerDecision.safe_metadata(decision)["capability_gap_category"] ==
             "mutable_commerce"
  end

  test "normalizes legacy needs_final_answer without emitting it in the active schema" do
    response =
      response(%{
        "turn_action" => "needs_final_answer",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "martillo reforzado",
        "answer_text" => ""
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
        "answer_text" => "Confirmame si el monto esta en USD o bolivares."
      })

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "needs_clarification"
    assert decision.clarification_question == "Confirmame si el monto esta en USD o bolivares."
    assert decision.needs_clarification
    refute decision.needs_tools
  end

  test "requires a normalized query for tool assessment" do
    response =
      response(%{
        "turn_action" => "tool_assessment",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "",
        "answer_text" => ""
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
          "answer_text" => ""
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
    defaults = %{
      "follow_up_reference" => "",
      "context_layers_used" => [],
      "planner_stage_echo" => "",
      "tool_activity_text" => "",
      "evidence_judgement" => "not_applicable",
      "capability_gap_category" => "none",
      "query_revision" => %{"reason" => "none", "revised_query" => ""},
      "evidence_fit_reason" => ""
    }

    %Response{
      content: Jason.encode!(Map.merge(defaults, content)),
      provider: "mock",
      model: "fake:test"
    }
  end
end
