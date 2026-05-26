defmodule ChatbotHubVe.Chat.PlannerDecisionTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.PlannerDecision
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response

  test "planner schema keeps clarification valid but prefers broad product search first" do
    properties =
      PlannerDecision.response_format()
      |> get_in(["json_schema", "schema", "properties"])

    assert get_in(properties, ["turn_action", "description"]) =~ "recomendaciones amplias"
    assert get_in(properties, ["turn_action", "description"]) =~ "needs_clarification"
    assert get_in(properties, ["normalized_query", "description"]) =~ "consulta general util"

    assert get_in(properties, ["needs_clarification", "description"]) =~
             "busqueda inicial razonable"

    assert get_in(properties, ["memory_patch", "description"]) =~ "Memoria semantica opcional"
    assert get_in(properties, ["memory_patch", "properties", "active_intent", "description"])
  end

  test "accepts optional planner semantic memory patch without changing routing" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => "regalo util para casa",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => "regalo util para casa", "limit" => 5}
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "none",
            "amount" => "",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "relevance",
          "required_evidence" => ["product_match"],
          "recommended_final_effort" => "medium",
          "memory_patch" => %{
            "active_intent" => "regalo util para casa",
            "known_constraints" => ["util", "para casa"],
            "conversation_goal" => "elegir una recomendacion practica"
          }
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.turn_action == "tool_assessment"
    assert decision.memory_patch_status == "accepted"
    assert decision.memory_patch["active_intent"] == "regalo util para casa"
    assert "util" in decision.memory_patch["known_constraints"]
  end

  test "accepts only bounded structured planner envelopes" do
    response = %Response{
      content:
        Jason.encode!(%{
          "answer_kind" => "comparison",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => "zapatos deportivos rojos", "limit" => 5}
          ],
          "needs_clarification" => false,
          "recommended_final_effort" => "medium",
          "normalized_query" => "zapatos deportivos rojos"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.answer_kind == "comparison"
    assert [%{tool: "search_products"}] = decision.tool_plan
    assert decision.recommended_final_effort == "medium"
    assert decision.normalized_query == "zapatos deportivos rojos"
  end

  test "accepts the evidence-oriented planner schema with ambiguous currency clarification" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_clarification",
          "catalog_intent" => "price_filter",
          "normalized_query" => "zapatos menos de 15",
          "needs_tools" => false,
          "tool_plan" => [],
          "needs_clarification" => true,
          "clarification_question" => "Quieres comparar menos de 15 USD o 15 VES?",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "lt",
            "amount" => "15",
            "currency" => "",
            "currency_source" => "ambiguous"
          },
          "ranking_strategy" => "cheapest",
          "required_evidence" => ["currency"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "needs_clarification"
    assert decision.catalog_intent == "price_filter"
    assert decision.price_filter["currency_source"] == "ambiguous"
    assert decision.clarification_question =~ "USD"
    refute decision.needs_tools
  end

  test "accepts explicit empty price filter shape for non-price planner decisions" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => "regalo para evento familiar",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => "regalo para evento familiar", "limit" => 5}
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "none",
            "amount" => "",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "relevance",
          "required_evidence" => ["product_match"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.catalog_intent == "product_recommendation"
    assert decision.price_filter == nil
    assert decision.needs_tools
  end

  test "ignores harmless partial price filter noise for non-price planner decisions" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => "regalo para evento familiar",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => "regalo para evento familiar", "limit" => 5}
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => %{"currency_source" => "none"},
          "ranking_strategy" => "relevance",
          "required_evidence" => ["product_match"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.price_filter == nil
    assert decision.needs_tools
  end

  test "ignores malformed active price filter noise when price filtering is not required" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => "ropa formal para hombre",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => "ropa formal para hombre", "limit" => 5}
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "gte",
            "amount" => ",",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "relevance",
          "required_evidence" => ["product_match"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.catalog_intent == "product_recommendation"
    assert decision.price_filter == nil
    assert decision.needs_tools
  end

  test "turns contradictory answer-now clarification flags into clarification decisions" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "answer_now",
          "catalog_intent" => "price_filter",
          "normalized_query" => "",
          "needs_tools" => false,
          "tool_plan" => [],
          "needs_clarification" => true,
          "clarification_question" =>
            "¿Qué tipo de ropa formal buscas y tienes alguna preferencia?",
          "simple_answer_text" => "¿Podrías indicarme qué tipo de prenda formal prefieres?",
          "price_filter" => %{
            "operator" => "none",
            "amount" => ",",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "relevance",
          "required_evidence" => [],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "needs_clarification"
    assert decision.answer_kind == "clarification"
    assert decision.clarification_question =~ "ropa formal"
    assert decision.simple_answer_text == ""
    assert decision.tool_plan == []
    assert decision.price_filter == nil
    assert decision.needs_clarification
    refute decision.needs_tools
  end

  test "turns post-tool needs-evidence clarification flags into clarification decisions" do
    response = %Response{
      content:
        Jason.encode!(%{
          "answer_kind" => "clarification",
          "catalog_intent" => "product_recommendation",
          "clarification_question" => "¿El presupuesto está en USD o en VES?",
          "completion_mode" => "needs_evidence",
          "needs_clarification" => true,
          "needs_tools" => false,
          "normalized_query" => "",
          "price_filter" => %{
            "operator" => "lte",
            "amount" => ".",
            "amount_max" => "15",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "cheapest",
          "recommended_final_effort" => "high",
          "required_evidence" => ["price", "availability"],
          "simple_answer_text" => "",
          "tool_plan" => [],
          "turn_action" => "tool_assessment"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "needs_clarification"
    assert decision.turn_action == "needs_clarification"
    assert decision.clarification_question =~ "USD"
    assert decision.required_evidence == []
    assert decision.tool_plan == []
    assert decision.needs_clarification
    refute decision.needs_tools
  end

  test "drops vague cheapest price filters without numeric amount" do
    response = %Response{
      content:
        Jason.encode!(%{
          "answer_kind" => "clarification",
          "catalog_intent" => "price_filter",
          "clarification_question" => "",
          "completion_mode" => "needs_evidence",
          "needs_clarification" => false,
          "needs_tools" => true,
          "normalized_query" => "regalo util hogar mas barato disponible",
          "price_filter" => %{
            "amount" => "lowest",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "inferred",
            "operator" => "lt"
          },
          "ranking_strategy" => "cheapest",
          "recommended_final_effort" => "high",
          "required_evidence" => ["price", "availability"],
          "simple_answer_text" => "",
          "tool_plan" => [%{"tool" => "search_products"}],
          "turn_action" => "needs_clarification"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.turn_action == "tool_assessment"
    assert decision.completion_mode == "needs_evidence"
    assert decision.ranking_strategy == "cheapest"
    assert decision.price_filter == nil
    assert decision.needs_tools
  end

  test "uses clarification question as visible answer text for answer-now greetings without clarification flag" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "answer_now",
          "catalog_intent" => "none",
          "normalized_query" => "",
          "needs_tools" => false,
          "tool_plan" => [%{"tool" => "search_products"}],
          "needs_clarification" => false,
          "clarification_question" => "¿En qué puedo ayudarte?",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "none",
            "amount" => "N/A",
            "amount_max" => "N-",
            "currency" => "VES",
            "currency_source" => "none"
          },
          "ranking_strategy" => "most_expensive",
          "required_evidence" => ["currency"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "answer_now"
    assert decision.simple_answer_text == "¿En qué puedo ayudarte?"
    assert decision.tool_plan == []
    refute decision.needs_clarification
  end

  test "reconciles contradictory answer-now tool decisions into tool assessment" do
    response = %Response{
      content:
        Jason.encode!(%{
          "turn_action" => "answer_now",
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "product_comparison",
          "normalized_query" => "router wifi doble banda cinta metrica 5m",
          "needs_tools" => true,
          "tool_plan" => [%{"tool" => "search_products"}],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "N/A",
          "price_filter" => %{
            "operator" => "none",
            "amount" => "",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "cheapest",
          "required_evidence" => ["price", "availability"],
          "recommended_final_effort" => "medium",
          "answer_kind" => "comparison"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.turn_action == "tool_assessment"
    assert decision.completion_mode == "needs_evidence"
    assert decision.needs_tools

    assert [%{arguments: %{"query" => "router wifi doble banda cinta metrica 5m"}}] =
             decision.tool_plan
  end

  test "drops stale planner tool plans when the model explicitly says tools are not needed" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "answer_now",
          "catalog_intent" => "none",
          "normalized_query" => "",
          "needs_tools" => false,
          "tool_plan" => [
            %{"tool" => "search_products"},
            %{"tool" => "search_products"}
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "¡Hola! ¿En qué puedo ayudarte?",
          "price_filter" => %{
            "operator" => "none",
            "amount" => "",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "relevance",
          "required_evidence" => [],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "answer_now"
    assert decision.simple_answer_text =~ "Hola"
    assert decision.tool_plan == []
    refute decision.needs_tools
  end

  test "turns ambiguous evidence price filters into currency clarification decisions" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "price_filter",
          "normalized_query" => "productos con presupuesto indicado",
          "needs_tools" => true,
          "tool_plan" => [
            %{
              "tool" => "search_products",
              "query" => "productos con presupuesto indicado",
              "limit" => 5
            }
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "lt",
            "amount" => "15",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "ambiguous"
          },
          "ranking_strategy" => "cheapest",
          "required_evidence" => ["price", "currency"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "needs_clarification"
    assert decision.catalog_intent == "price_filter"
    assert decision.clarification_question =~ "USD"
    assert decision.clarification_question =~ "bolivares"
    refute decision.needs_tools
  end

  test "rejects malformed required price filters for evidence price-filter decisions" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "price_filter",
          "normalized_query" => "productos con presupuesto indicado",
          "needs_tools" => true,
          "tool_plan" => [
            %{
              "tool" => "search_products",
              "query" => "productos con presupuesto indicado",
              "limit" => 5
            }
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "lt",
            "amount" => ",",
            "amount_max" => "",
            "currency" => "USD",
            "currency_source" => "explicit"
          },
          "ranking_strategy" => "cheapest",
          "required_evidence" => ["price"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "invalid_price_filter"}
  end

  test "response format requires a fully shaped price filter object" do
    schema = PlannerDecision.response_format()["json_schema"]["schema"]

    assert "price_filter" in schema["required"]

    assert schema["properties"]["price_filter"]["required"] == [
             "operator",
             "amount",
             "amount_max",
             "currency",
             "currency_source"
           ]

    assert "none" in schema["properties"]["price_filter"]["properties"]["operator"]["enum"]
  end

  test "rejects wrapped planner JSON and records safe invalid JSON diagnostics" do
    content = """
    El plan es este para user@example.com:

    ```json
    #{Jason.encode!(%{"completion_mode" => "answer_now", "catalog_intent" => "none"})}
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

  test "requires planner-authored visible text for cannot_answer_safely" do
    base = %{
      "completion_mode" => "cannot_answer_safely",
      "catalog_intent" => "other",
      "normalized_query" => "",
      "needs_tools" => false,
      "tool_plan" => [],
      "needs_clarification" => true,
      "clarification_question" => "",
      "simple_answer_text" => "",
      "price_filter" => %{
        "operator" => "none",
        "amount" => "",
        "amount_max" => "",
        "currency" => "",
        "currency_source" => "none"
      },
      "ranking_strategy" => "relevance",
      "required_evidence" => [],
      "recommended_final_effort" => "medium"
    }

    response = %Response{content: Jason.encode!(base), provider: "mock", model: "fake:test"}

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "clarification_required"}

    response = %Response{
      content:
        Jason.encode!(%{
          base
          | "clarification_question" =>
              "No puedo responder eso con seguridad desde la informacion disponible."
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "cannot_answer_safely"
    assert decision.needs_clarification
    assert decision.clarification_question =~ "seguridad"
    refute decision.needs_tools
  end

  test "rejects low final effort in the new planner schema" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "product_discovery",
          "normalized_query" => "zapatos",
          "needs_tools" => true,
          "tool_plan" => [%{"tool" => "search_products", "query" => "zapatos", "limit" => 5}],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "ranking_strategy" => "relevance",
          "required_evidence" => ["product_match"],
          "recommended_final_effort" => "low"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "invalid_final_effort"}
  end

  test "normalizes harmless planner flag and argument inconsistencies" do
    response = %Response{
      content:
        Jason.encode!(%{
          "answer_kind" => "grounded",
          "needs_tools" => false,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => "", "limit" => "3"}
          ],
          "needs_clarification" => false,
          "recommended_final_effort" => "low",
          "normalized_query" => "zapatos"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.needs_tools
    assert [%{arguments: %{"query" => "zapatos", "limit" => 3}}] = decision.tool_plan
    assert decision.recommended_final_effort == "medium"
  end

  test "reconciles answer_now with a useful tool plan as evidence mode" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "answer_now",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => "productos para fiesta",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => "productos para fiesta", "limit" => 5}
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "Te ayudo con opciones.",
          "price_filter" => %{
            "operator" => "none",
            "amount" => "",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "relevance",
          "required_evidence" => ["product_match"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.completion_mode == "needs_evidence"
    assert decision.needs_tools
    assert decision.simple_answer_text == ""

    assert [%{arguments: %{"query" => "productos para fiesta", "limit" => 5}}] =
             decision.tool_plan
  end

  test "does not let placeholder query strings reach the tool plan" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => "ropa formal para evento",
          "needs_tools" => true,
          "tool_plan" => [%{"tool" => "search_products", "query" => "nil", "limit" => 5}],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "none",
            "amount" => "",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "relevance",
          "required_evidence" => ["product_match"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert [%{arguments: %{"query" => "ropa formal para evento"}}] = decision.tool_plan
    refute inspect(PlannerDecision.safe_metadata(decision)) =~ "nil"
  end

  test "rejects evidence decisions when both normalized query and tool query are placeholders" do
    response = %Response{
      content:
        Jason.encode!(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => "null",
          "needs_tools" => true,
          "tool_plan" => [%{"tool" => "search_products", "query" => "nil", "limit" => 5}],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => %{
            "operator" => "none",
            "amount" => "",
            "amount_max" => "",
            "currency" => "",
            "currency_source" => "none"
          },
          "ranking_strategy" => "relevance",
          "required_evidence" => ["product_match"],
          "recommended_final_effort" => "medium"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "query_required"}
  end

  test "deduplicates repeated safe planner tools before enforcing the visible tool ceiling" do
    response = %Response{
      content:
        Jason.encode!(%{
          "answer_kind" => "grounded",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => "limpiador poceta", "limit" => 5},
            %{"tool" => "search_products", "query" => "limpiador poceta", "limit" => 5}
          ],
          "needs_clarification" => false,
          "recommended_final_effort" => "medium",
          "normalized_query" => "limpiador poceta"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)

    assert [
             %{tool: "search_products", arguments: %{"query" => "limpiador poceta", "limit" => 5}}
           ] = decision.tool_plan
  end

  test "rejects tools outside the simplified planner-visible discovery contract" do
    response = %Response{
      content:
        Jason.encode!(%{
          "answer_kind" => "grounded",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "get_product_context", "external_id" => ""}
          ],
          "needs_clarification" => false,
          "recommended_final_effort" => "low",
          "normalized_query" => "limpiador poceta"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "unknown_tool"}
  end

  test "rejects unknown tools without exposing raw planner content" do
    response = %Response{
      content:
        Jason.encode!(%{
          "answer_kind" => "grounded",
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "delete_product", "query" => "zapatos", "limit" => 5}
          ],
          "needs_clarification" => false,
          "recommended_final_effort" => "low",
          "normalized_query" => "zapatos"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:error, %Error{type: :invalid_response} = error} =
             PlannerDecision.from_response(response)

    assert error.metadata == %{"contract_failure" => "unknown_tool"}
  end
end
