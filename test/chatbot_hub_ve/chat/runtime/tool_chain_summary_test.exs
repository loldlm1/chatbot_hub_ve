defmodule ChatbotHubVe.Chat.Runtime.ToolChainSummaryTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.Runtime.ToolChainSummary

  test "builds bounded deterministic summary from native tool state" do
    summary =
      ToolChainSummary.build(%{
        native_rounds: 2,
        tool_names: ["search_catalog", "get_live_facts", "search_catalog"],
        tool_results: [
          %{tool: "search_catalog", query: "martillo reforzado"},
          %{"tool" => "search_catalog", "query" => "martillo reforzado"}
        ],
        tools_evidence: %{
          "evidence_status" => "sufficient",
          "candidate_count" => 5,
          "matched_count" => 3,
          "filtered_count" => 1,
          "tool_result_count" => 3,
          "failed_tool_count" => 0,
          "ranking_strategy" => "relevance",
          "price_filter" => %{"operator" => "lte", "amount" => "15", "currency" => "USD"},
          "required_evidence" => ["product_match", "price"],
          "limitations" => ["Catalogo sin politicas conectadas."]
        }
      })

    assert summary["rounds"] == 2
    assert summary["tools_called"] == ["search_catalog", "get_live_facts"]
    assert summary["queries"] == ["martillo reforzado"]
    assert summary["evidence_status"] == "sufficient"
    assert summary["candidate_count"] == 5
    assert summary["matched_count"] == 3
    assert summary["filtered_count"] == 1
    assert summary["retrieved_candidate_count"] == 5
    assert summary["usable_match_count"] == 3
    assert summary["filtered_out_count"] == 1
    assert summary["tool_result_count"] == 3
    assert summary["failed_tool_count"] == 0
    assert summary["ranking_strategy"] == "relevance"

    assert summary["price_filter"] == %{
             "operator" => "lte",
             "amount" => "15",
             "currency" => "USD"
           }

    assert summary["required_evidence"] == ["product_match", "price"]
    assert summary["limitations"] == ["Catalogo sin politicas conectadas."]
  end

  test "omits empty optional values" do
    assert ToolChainSummary.build(%{tool_names: [], tool_results: [], tools_evidence: %{}}) == %{
             "rounds" => 0
           }
  end
end
