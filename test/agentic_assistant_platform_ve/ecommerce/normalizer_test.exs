defmodule AgenticAssistantPlatformVe.Ecommerce.NormalizerTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Ecommerce.Error
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.Ecommerce.Normalizer
  alias AgenticAssistantPlatformVe.Ecommerce.Product
  alias AgenticAssistantPlatformVe.Ecommerce.ProductPage

  test "normalizes the canonical product example into an internal struct" do
    assert {:ok, %Product{} = product} =
             "priv/examples/ecommerce_contract/product.json"
             |> File.read!()
             |> Jason.decode!()
             |> Normalizer.normalize_product()

    assert product.contract_version == "2026-05-07"
    assert product.external_id == "prod_123"
    assert product.name == "Franela de algodon negra"
    assert product.currency == "VES"
    assert product.price_min == "1310.40"
    assert product.reference_currency == "USD"
    assert product.reference_price_min == "12.00"
    assert product.exchange_rate == "109.20"
    assert product.exchange_rate_updated_at == ~U[2026-05-07 00:00:00Z]
    assert product.updated_at == ~U[2026-05-07 00:00:00Z]
  end

  test "normalizes a product page with full pagination context" do
    product = product_payload()

    payload = %{
      "contract_version" => "2026-05-07",
      "products" => [Map.delete(product, "contract_version")],
      "pagination" => %{
        "next_cursor" => "cursor_next",
        "previous_cursor" => "cursor_prev",
        "has_more" => true,
        "page_size" => 25,
        "total_count" => 100
      }
    }

    assert {:ok, %ProductPage{} = page} = Normalizer.normalize_product_page(payload)

    assert page.next_cursor == "cursor_next"
    assert page.previous_cursor == "cursor_prev"
    assert page.has_more
    assert page.page_size == 25
    assert page.total_count == 100
    assert [%Product{external_id: "prod_123"}] = page.products
  end

  test "normalizes simple policy payloads" do
    payload = %{
      "contract_version" => "2026-05-07",
      "policies" => [
        %{
          "type" => "shipping",
          "title" => "Shipping",
          "body" => "Orders ship after confirmation.",
          "url" => "https://store.example.com/policies/shipping",
          "updated_at" => "2026-05-07T00:00:00Z"
        }
      ]
    }

    assert {:ok, [policy]} = Normalizer.normalize_policies(payload)

    assert policy.type == "shipping"
    assert policy.title == "Shipping"
    assert policy.updated_at == ~U[2026-05-07 00:00:00Z]
  end

  test "normalizes live facts from the example response" do
    assert {:ok, [%LiveFact{} = live_fact]} =
             "priv/examples/ecommerce_contract/live_facts_response.json"
             |> File.read!()
             |> Jason.decode!()
             |> Normalizer.normalize_live_facts()

    assert live_fact.external_id == "prod_123"
    assert live_fact.sku == "FRAN-NEG-M"
    assert live_fact.currency == "VES"
    assert live_fact.price == "1310.40"
    assert live_fact.reference_currency == "USD"
    assert live_fact.reference_price == "12.00"
    assert live_fact.exchange_rate == "109.20"
    assert live_fact.exchange_rate_updated_at == ~U[2026-05-07 00:00:00Z]
    assert live_fact.available_quantity == 8
  end

  test "normalizes live fact request identifiers" do
    assert {:ok, products} =
             Normalizer.normalize_live_fact_request([
               %{external_id: "prod_123"},
               %{"sku" => "FRAN-NEG-M"}
             ])

    assert products == [%{"external_id" => "prod_123"}, %{"sku" => "FRAN-NEG-M"}]
  end

  test "rejects malformed and unsupported payloads with typed errors" do
    assert {:error, %Error{type: :malformed_payload, details: %{field: "external_id"}}} =
             product_payload()
             |> Map.delete("external_id")
             |> Normalizer.normalize_product()

    assert {:error, %Error{type: :unsupported_contract_version}} =
             product_payload()
             |> Map.put("contract_version", "1999-01-01")
             |> Normalizer.normalize_product()

    assert {:error, %Error{type: :malformed_payload, details: %{field: "price_min"}}} =
             product_payload()
             |> Map.put("price_min", 12.50)
             |> Normalizer.normalize_product()

    assert {:error, %Error{type: :malformed_payload}} =
             Normalizer.normalize_live_fact_request([%{}])
  end

  defp product_payload do
    "priv/examples/ecommerce_contract/product.json"
    |> File.read!()
    |> Jason.decode!()
  end
end
