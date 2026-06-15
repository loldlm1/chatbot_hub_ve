defmodule AgenticAssistantPlatformVe.Chat.AnswerClaimsTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.AnswerClaims

  test "extracts Spanish price, availability, purchasability, and policy signals safely" do
    report =
      AnswerClaims.extract(
        "La manguera cuesta USD 12,00, esta disponible y puedes agregarla al carrito."
      )

    assert report["version"] == "answer_claims_v2"
    assert report["claim_count"] == 3
    assert "price" in report["claim_categories"]
    assert "availability" in report["claim_categories"]
    assert "purchasability" in report["claim_categories"]

    price = Enum.find(report["claims"], &(&1["category"] == "price"))
    assert price["polarity"] == "positive"
    assert price["claim_kind"] == "grounded_fact_claim"

    purchasability = Enum.find(report["claims"], &(&1["category"] == "purchasability"))
    assert purchasability["claim_kind"] == "purchase_action_invitation"

    assert [%{"amount" => "12", "currency" => "USD", "kind" => "currency_amount"}] =
             price["values"]

    safe = AnswerClaims.safe_metadata(report)
    assert safe["claim_categories"] == report["claim_categories"]
    assert "purchase_action_invitation" in safe["claim_kinds"]
    assert safe["claim_kind_counts"]["purchase_action_invitation"] == 1
    assert safe["claim_polarities"]["positive"] == 3

    refute inspect({report, safe}) =~ "manguera"
    refute inspect({report, safe}) =~ "carrito"
  end

  test "marks limitations so absent evidence can be explained without inventing facts" do
    report =
      AnswerClaims.extract(
        "No puedo confirmar envio, garantia ni metodos de pago sin evidencia de la tienda."
      )

    assert report["claim_count"] == 3
    assert "delivery" in report["claim_categories"]
    assert "warranty" in report["claim_categories"]
    assert "payment_method" in report["claim_categories"]
    assert Enum.all?(report["claims"], &(&1["polarity"] == "limitation"))
    assert Enum.all?(report["claims"], &(&1["claim_kind"] == "limitation_wording"))
  end

  test "separates grounded purchasability facts from purchase action invitations" do
    fact_report = AnswerClaims.extract("La manguera se puede comprar en la tienda.")
    action_report = AnswerClaims.extract("Agregala al carrito y completa el pedido.")

    fact = Enum.find(fact_report["claims"], &(&1["category"] == "purchasability"))
    action = Enum.find(action_report["claims"], &(&1["category"] == "purchasability"))

    assert fact["claim_kind"] == "grounded_purchasability_fact"
    assert action["claim_kind"] == "purchase_action_invitation"
  end

  test "normalizes negative stock signals without raw answer text" do
    report = AnswerClaims.extract("El producto esta agotado y sin stock.")

    assert "stock" in report["claim_categories"]
    claim = Enum.find(report["claims"], &(&1["category"] == "stock"))
    assert claim["polarity"] == "negative"
    refute inspect(report) =~ "agotado"
  end

  test "normalizes localized thousands separators without truncating the price" do
    examples = [
      {"Cuesta VES 5.216,01.", "5216.01"},
      {"Cuesta VES 5,216.01.", "5216.01"},
      {"Cuesta 4.000 VES.", "4000"},
      {"El precio es 1.234.567,89 bolivares.", "1234567.89"}
    ]

    for {answer, expected_amount} <- examples do
      report = AnswerClaims.extract(answer)
      price = Enum.find(report["claims"], &(&1["category"] == "price"))

      assert [%{"amount" => ^expected_amount, "currency" => "VES"}] = price["values"]
    end
  end
end
