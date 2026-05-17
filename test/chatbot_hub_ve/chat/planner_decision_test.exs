defmodule ChatbotHubVe.Chat.PlannerDecisionTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.PlannerDecision
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response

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
