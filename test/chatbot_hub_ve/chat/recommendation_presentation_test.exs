defmodule ChatbotHubVe.Chat.RecommendationPresentationTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.RAG.Context
  alias ChatbotHubVe.RAG.ProductResult
  alias ChatbotHubVe.RAG.Query

  test "normalizes a structured OpenRouter answer and exposes only selected ordered cards" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "La manguera flexible lavamanos es la opcion mas adecuada.",
          "card_mode" => "recommended",
          "selected_products" => [
            %{"external_id" => "prod_manguera"},
            %{"external_id" => "prod_compresor"}
          ]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert normalized.content == "La manguera flexible lavamanos es la opcion mas adecuada."

    assert presentation == %{
             mode: "recommended",
             selected_products: [
               %{"external_id" => "prod_manguera"},
               %{"external_id" => "prod_compresor"}
             ],
             selected_citation_keys: ["P3", "P1"]
           }

    public_grounding =
      RecommendationPresentation.public_grounding_metadata(context, presentation)

    assert public_grounding["presentation"] == %{"mode" => "recommended"}

    assert Enum.map(public_grounding["citations"], & &1["title"]) == [
             "Manguera flexible lavamanos",
             "Compresor aire portatil"
           ]

    assert hd(public_grounding["citations"])["reference_currency"] == "USD"
    assert hd(public_grounding["citations"])["reference_price"] == "12.00"

    refute inspect(public_grounding) =~ "\"P3\""
    refute inspect(public_grounding) =~ "\"P1\""
  end

  test "normalizes a structured Cerebras answer with the same envelope contract" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "La manguera flexible lavamanos es la opcion mas adecuada.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        }),
        provider: "cerebras",
        model: "gpt-oss-120b"
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert normalized.content == "La manguera flexible lavamanos es la opcion mas adecuada."

    assert presentation == %{
             mode: "recommended",
             selected_products: [%{"external_id" => "prod_manguera"}],
             selected_citation_keys: ["P3"]
           }
  end

  test "degrades invalid or unsupported selected products to no public cards" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "Puedo ayudarte a revisar opciones.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_inexistente"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation == %{mode: "none", selected_products: [], selected_citation_keys: []}

    assert normalized.metadata["recommendation_presentation_issue"] ==
             "invalid_presentation_products"

    assert RecommendationPresentation.public_grounding_metadata(context, presentation) == %{
             "retrieval_mode" => "lexical",
             "live_facts_status" => "skipped",
             "presentation" => %{"mode" => "none"}
           }
  end

  test "replaces unsupported product claims when no selected product validates" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "He encontrado un producto ideal para aplicar antes de pintar. Deseas agregarlo a tu compra?",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_inexistente"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation == %{mode: "none", selected_products: [], selected_citation_keys: []}

    assert normalized.content ==
             "No encontre un producto adecuado en el catalogo conectado para esa solicitud. Puedo seguir buscando si me das otro nombre, material o uso especifico, o ayudarte con alternativas relacionadas disponibles."

    assert normalized.metadata["recommendation_presentation_issue"] ==
             "invalid_presentation_products;unsupported_product_claim_without_citations"
  end

  test "keeps no-match answers card-free even when RAG found candidates" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "No dispongo de un producto adecuado para esa reparacion.",
          "card_mode" => "none",
          "selected_products" => [%{"external_id" => "prod_compresor"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation == %{mode: "none", selected_products: [], selected_citation_keys: []}
    assert normalized.metadata["recommendation_presentation_issue"] == "invalid_presentation_keys"

    refute Map.has_key?(
             RecommendationPresentation.public_grounding_metadata(context, presentation),
             "citations"
           )
  end

  test "removes cart mutation wording while keeping validated product cards" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "La manguera flexible lavamanos es la opcion mas adecuada. Deseas agregarla a tu compra?",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation.mode == "recommended"
    assert normalized.content == "La manguera flexible lavamanos es la opcion mas adecuada."

    assert normalized.metadata["recommendation_presentation_issue"] ==
             "read_only_cart_language_removed"
  end

  test "removes internal identifiers from customer-visible answer text" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "La manguera flexible lavamanos es practica. external_id: prod_manguera SKU: HUB-1 [P3]",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation.mode == "recommended"
    assert normalized.content == "La manguera flexible lavamanos es practica."

    assert normalized.metadata["recommendation_presentation_issue"] ==
             "customer_identifier_language_removed"
  end

  test "rejects visible incomplete search or verification language" do
    context = context_fixture()

    assert {:error, error} =
             RecommendationPresentation.normalize_response(
               response_fixture(
                 Jason.encode!(%{
                   "answer_text" => "Dame un momento y reviso el catalogo para confirmar.",
                   "card_mode" => "none",
                   "selected_products" => []
                 })
               ),
               context
             )

    assert error.type == :invalid_response
    assert error.metadata == %{"contract_failure" => "incomplete_tool_intent_visible"}
  end

  test "rejects planner fast paths that make catalog claims" do
    assert {:error, error} =
             RecommendationPresentation.validate_planner_fast_path(
               "Tenemos zapatos deportivos disponibles para entrega.",
               "planner_simple_answer"
             )

    assert error.type == :invalid_response
    assert error.metadata == %{"contract_failure" => "fast_path_catalog_claim"}
  end

  test "classifies malformed OpenRouter answers without storing raw content" do
    context = context_fixture()

    assert {:error, error} =
             RecommendationPresentation.normalize_response(
               response_fixture("answer_text: buena respuesta"),
               context
             )

    assert error.type == :invalid_response
    assert error.message == "Assistant answer contract is invalid JSON"
    assert error.metadata == %{"contract_failure" => "invalid_json"}
  end

  test "classifies missing required fields and blank visible answers" do
    context = context_fixture()

    assert {:error, missing_fields_error} =
             RecommendationPresentation.normalize_response(
               response_fixture(Jason.encode!(%{"answer_text" => "Hola"})),
               context
             )

    assert missing_fields_error.message == "Assistant answer contract is missing required fields"
    assert missing_fields_error.metadata == %{"contract_failure" => "missing_required_fields"}

    assert {:error, blank_answer_error} =
             RecommendationPresentation.normalize_response(
               response_fixture(
                 Jason.encode!(%{
                   "answer_text" => "   ",
                   "card_mode" => "none",
                   "selected_products" => []
                 })
               ),
               context
             )

    assert blank_answer_error.message == "Assistant answer text is missing"
    assert blank_answer_error.metadata == %{"contract_failure" => "blank_answer_text"}
  end

  defp context_fixture do
    scope = scope_fixture()
    {:ok, query} = Query.new(scope, "lavamanos")

    results =
      [
        product_result("prod_compresor", "Compresor aire portatil"),
        product_result("prod_lavaplatos", "Lavaplatos liquido"),
        product_result("prod_manguera", "Manguera flexible lavamanos")
      ]

    Context.from_results(query, results, retrieval_mode: "lexical")
  end

  defp product_result(external_id, name) do
    product =
      struct(ChatbotHubVe.Catalog.ProductDocument,
        id: System.unique_integer([:positive]),
        external_id: external_id,
        name: name,
        url: "https://store.example.com/products/#{external_id}",
        categories: [],
        metadata: %{
          "price_reference" => %{
            "reference_currency" => "USD",
            "reference_price_min" => "12.00",
            "reference_price_max" => "12.00",
            "exchange_rate" => "109.20",
            "exchange_rate_updated_at" => "2026-05-07T00:00:00Z"
          }
        }
      )

    ProductResult.new(product, 1.0, "lexical")
  end

  defp response_fixture(content, opts \\ []) do
    %Response{
      content: content,
      provider: Keyword.get(opts, :provider, "openrouter"),
      model: Keyword.get(opts, :model, "openai/gpt-oss-120b:free")
    }
  end
end
