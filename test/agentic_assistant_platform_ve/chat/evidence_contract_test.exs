defmodule AgenticAssistantPlatformVe.Chat.EvidenceContractTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.EvidenceContract

  test "budgeted XML rendering keeps a valid XML payload instead of slicing text" do
    contract =
      EvidenceContract.from_tools_evidence(%{
        "evidence_status" => "sufficient",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => String.duplicate("producto ", 40),
        "products" => [
          %{
            "external_id" => "prod_1",
            "sku" => "SKU-1",
            "title" => String.duplicate("Producto amplio ", 20),
            "price" => "10.00",
            "currency" => "USD"
          }
        ]
      })

    rendered = EvidenceContract.render_xml(contract, character_budget: 240)

    assert rendered =~ "<evidencia_del_catalogo>"
    assert rendered =~ "</evidencia_del_catalogo>"
    assert rendered =~ "Usa la evidencia del catalogo como fuente unica"

    [xml] =
      Regex.run(
        ~r/<evidencia_del_catalogo>\s*(.*?)\s*<\/evidencia_del_catalogo>/s,
        rendered,
        capture: :all_but_first
      )

    assert xml =~ "<evidence_status>sufficient</evidence_status>"
    assert xml =~ "<catalog_intent>product_recommendation</catalog_intent>"
    refute xml =~ "{"
    refute xml =~ "\"evidence_status\""
  end

  test "normalizes server retrieval status and compact VES/USD product evidence" do
    contract =
      EvidenceContract.from_tools_evidence(%{
        "evidence_status" => "partial",
        "server_retrieval_status" => "candidates_found",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "limpiador poceta",
        "products" => [
          %{
            "external_id" => "prod_ves",
            "title" => "Limpiador para poceta",
            "description_excerpt" => String.duplicate("Descripcion ", 40),
            "currency" => "VES",
            "price" => "1310.40",
            "price_ves" => "VES 1310.40",
            "price_usd" => "USD 12.00",
            "match_signals" => %{
              "score" => 0.91,
              "retrieval_mode" => "semantic",
              "score_band" => "strong"
            }
          },
          %{
            "external_id" => "prod_usd",
            "title" => "Cepillo sanitario",
            "currency" => "USD",
            "price" => "5.50",
            "price_usd" => "USD 5.50"
          },
          %{
            "external_id" => "prod_unknown",
            "title" => "Producto sin precio"
          }
        ]
      })

    assert contract["evidence_status"] == "partial"
    assert contract["server_retrieval_status"] == "candidates_found"

    [ves, usd, unknown] = contract["products"]

    assert ves["price_ves"] == "VES 1310.40"
    assert ves["price_usd"] == "USD 12.00"
    assert String.length(ves["description_excerpt"]) <= 220
    assert ves["match_signals"]["score"] == 0.91
    assert ves["match_signals"]["score_band"] == "strong"

    assert usd["price_usd"] == "USD 5.50"
    refute Map.has_key?(usd, "price_ves")

    refute Map.has_key?(unknown, "price_ves")
    refute Map.has_key?(unknown, "price_usd")
  end

  test "keeps only top three products by default for prompt cost control" do
    contract =
      EvidenceContract.from_tools_evidence(%{
        "evidence_status" => "sufficient",
        "server_retrieval_status" => "candidates_found",
        "catalog_intent" => "product_recommendation",
        "normalized_query" => "limpiador general",
        "products" => products_with_scores([0.95, 0.81, 0.72, 0.55, 0.42])
      })

    assert Enum.map(contract["products"], & &1["title"]) == [
             "Producto 1",
             "Producto 2",
             "Producto 3"
           ]

    assert contract["allowed_product_ids"] == ["product_1", "product_2", "product_3"]
  end

  test "allows five products for explicit comparison or close-score evidence" do
    comparison_contract =
      EvidenceContract.from_tools_evidence(%{
        "evidence_status" => "sufficient",
        "server_retrieval_status" => "candidates_found",
        "catalog_intent" => "price_comparison",
        "ranking_strategy" => "cheapest",
        "products" => products_with_scores([0.95, 0.81, 0.72, 0.55, 0.42])
      })

    close_score_contract =
      EvidenceContract.from_tools_evidence(%{
        "evidence_status" => "sufficient",
        "server_retrieval_status" => "candidates_found",
        "catalog_intent" => "product_recommendation",
        "products" => products_with_scores([0.95, 0.93, 0.91, 0.89, 0.88])
      })

    assert comparison_contract["allowed_product_ids"] == [
             "product_1",
             "product_2",
             "product_3",
             "product_4",
             "product_5"
           ]

    assert close_score_contract["allowed_product_ids"] == [
             "product_1",
             "product_2",
             "product_3",
             "product_4",
             "product_5"
           ]
  end

  defp products_with_scores(scores) do
    scores
    |> Enum.with_index(1)
    |> Enum.map(fn {score, index} ->
      %{
        "external_id" => "prod_#{index}",
        "title" => "Producto #{index}",
        "description_excerpt" => String.duplicate("Descripcion #{index} ", 30),
        "currency" => "USD",
        "price" => "#{index}.00",
        "price_usd" => "USD #{index}.00",
        "match_signals" => %{"score" => score}
      }
    end)
  end
end
