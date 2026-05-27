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

    assert rendered =~ "<evidencia_del_catalogo>"
    assert rendered =~ "</evidencia_del_catalogo>"
    assert rendered =~ "Usa la evidencia del catalogo como fuente unica"

    [json] =
      Regex.run(~r/<evidencia_del_catalogo>\s*(.*?)\s*<\/evidencia_del_catalogo>/s, rendered,
        capture: :all_but_first
      )

    assert {:ok, decoded} = Jason.decode(json)
    assert decoded["evidence_status"] == "sufficient"
  end
end
