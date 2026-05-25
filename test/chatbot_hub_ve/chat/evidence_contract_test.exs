defmodule ChatbotHubVe.Chat.EvidenceContractTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.EvidenceContract

  test "budgeted XML rendering keeps a valid JSON payload instead of slicing text" do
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

    assert rendered =~ "<catalog_evidence>"
    assert rendered =~ "</catalog_evidence>"
    assert rendered =~ "- Usa catalog_evidence como fuente unica"

    [json] =
      Regex.run(~r/<catalog_evidence>\s*(.*?)\s*<\/catalog_evidence>/s, rendered,
        capture: :all_but_first
      )

    assert {:ok, decoded} = Jason.decode(json)
    assert decoded["evidence_status"] == "sufficient"
  end
end
