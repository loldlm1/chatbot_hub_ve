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
          "needs_tool" => true,
          "tool_goal" => "search_products",
          "needs_clarification" => false,
          "recommended_final_effort" => "medium",
          "normalized_query" => "zapatos deportivos rojos"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:ok, decision} = PlannerDecision.from_response(response)
    assert decision.answer_kind == "comparison"
    assert decision.recommended_final_effort == "medium"
    assert decision.normalized_query == "zapatos deportivos rojos"
  end

  test "rejects malformed or contradictory planner envelopes" do
    response = %Response{
      content:
        Jason.encode!(%{
          "answer_kind" => "grounded",
          "needs_tool" => false,
          "tool_goal" => "search_products",
          "needs_clarification" => false,
          "recommended_final_effort" => "low",
          "normalized_query" => "zapatos"
        }),
      provider: "mock",
      model: "fake:test"
    }

    assert {:error, %Error{type: :invalid_response}} =
             PlannerDecision.from_response(response)
  end
end
