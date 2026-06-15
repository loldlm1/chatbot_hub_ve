defmodule AgenticAssistantPlatformVe.Chat.Runtime.ToolChainSummaryTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.Runtime.ToolChainSummary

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
          "server_retrieval_status" => "candidates_found",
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

    assert summary["query_history"] == [
             %{
               "query" => "martillo reforzado",
               "normalized_query" => "martillo reforzado"
             }
           ]

    assert summary["latest_query_change"]["status"] == "duplicate"
    assert summary["evidence_status"] == "sufficient"
    assert summary["server_retrieval_status"] == "candidates_found"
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

  test "classifies duplicate and material Spanish query revisions deterministically" do
    previous = [
      "limpiador inodoro para eliminar manchas oscuras sarro poceta sucia"
    ]

    duplicate = "  Limpiador, INODORO para eliminar manchas oscuras: sarro poceta sucia! "

    refute ToolChainSummary.materially_different_query?(duplicate, previous)
    assert ToolChainSummary.duplicate_query?(duplicate, previous)

    not_material = "limpiador para inodoro sarro poceta"

    refute ToolChainSummary.materially_different_query?(not_material, [
             "limpiador inodoro sarro poceta"
           ])

    refined = "limpiador inodoro quitamanchas sarro desinfectante poceta"

    assert ToolChainSummary.materially_different_query?(refined, previous)

    assert %{
             "status" => "material",
             "added_terms" => added_terms,
             "removed_terms" => removed_terms
           } = ToolChainSummary.query_change(refined, previous)

    assert "desinfectante" in added_terms
    assert "quitamanchas" in added_terms
    assert "manchas" in removed_terms
    assert "oscuras" in removed_terms
  end
end
