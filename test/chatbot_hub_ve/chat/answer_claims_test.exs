defmodule ChatbotHubVe.Chat.AnswerClaimsTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.AnswerClaims

  test "extracts Spanish price, availability, purchasability, and policy signals safely" do
    report =
      AnswerClaims.extract(
        "La manguera cuesta USD 12,00, esta disponible y puedes agregarla al carrito."
      )

    assert report["version"] == "answer_claims_v1"
    assert report["claim_count"] == 3
    assert "price" in report["claim_categories"]
    assert "availability" in report["claim_categories"]
    assert "purchasability" in report["claim_categories"]

    price = Enum.find(report["claims"], &(&1["category"] == "price"))
    assert price["polarity"] == "positive"

    assert [%{"amount" => "12", "currency" => "USD", "kind" => "currency_amount"}] =
             price["values"]

    safe = AnswerClaims.safe_metadata(report)
    assert safe["claim_categories"] == report["claim_categories"]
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
  end

  test "normalizes negative stock signals without raw answer text" do
    report = AnswerClaims.extract("El producto esta agotado y sin stock.")

    assert "stock" in report["claim_categories"]
    claim = Enum.find(report["claims"], &(&1["category"] == "stock"))
    assert claim["polarity"] == "negative"
    refute inspect(report) =~ "agotado"
  end
end
