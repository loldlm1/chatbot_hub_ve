defmodule AgenticAssistantPlatformVe.Chat.RecommendationPresentationTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.RAG.Context
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.RAG.Query
  alias AgenticAssistantPlatformVe.Tenants.Tenant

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

  test "normalizes a structured OpenRouter answer with the same envelope contract" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "La manguera flexible lavamanos es la opcion mas adecuada.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        }),
        provider: "openrouter",
        model: "openai/gpt-oss-120b"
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

  test "public grounding metadata includes safe store source fields only" do
    context = store_context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "Los zapatos rojos son una buena opcion.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_store"}]
        })
      )

    assert {:ok, _normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert %{"citations" => [card]} =
             RecommendationPresentation.public_grounding_metadata(context, presentation)

    assert card["store_name"] == "Store A"
    assert card["source_store_id"] == "source-store-a"
    assert card["source_label"] == "Store A / source-store-a"
    refute inspect(card) =~ "987"
    refute inspect(card) =~ "654"
    refute inspect(card) =~ "secret"
  end

  test "rejects invalid or unsupported selected products for contract retry" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "Puedo ayudarte a revisar opciones.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_inexistente"}]
        })
      )

    assert {:error, error} = RecommendationPresentation.normalize_response(response, context)
    assert error.metadata["contract_failure"] == "invalid_selected_products"
  end

  test "does not store answer text when selected products are invalid" do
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

    assert {:error, error} = RecommendationPresentation.normalize_response(response, context)
    assert error.metadata["contract_failure"] == "invalid_selected_products"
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

  test "preserves cart wording while keeping validated product cards" do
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

    assert normalized.content ==
             "La manguera flexible lavamanos es la opcion mas adecuada. Deseas agregarla a tu compra?"

    refute Map.has_key?(normalized.metadata, "recommendation_presentation_issue")
  end

  test "preserves answer text that includes internal identifiers" do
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

    assert normalized.content ==
             "La manguera flexible lavamanos es practica. external_id: prod_manguera SKU: HUB-1 [P3]"

    refute Map.has_key?(normalized.metadata, "recommendation_presentation_issue")
  end

  test "preserves sufficient grounded answer text while validating product cards" do
    context = context_fixture(%{"evidence_status" => "sufficient"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "Te recomiendo Producto Inventado con SKU XYZ.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation.mode == "recommended"
    assert normalized.content == "Te recomiendo Producto Inventado con SKU XYZ."

    public_grounding =
      RecommendationPresentation.public_grounding_metadata(context, presentation)

    assert [%{"title" => "Manguera flexible lavamanos"}] = public_grounding["citations"]
  end

  test "allows high-risk visible facts that match selected product evidence" do
    context = context_fixture(%{"evidence_status" => "sufficient"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "La manguera flexible lavamanos cuesta USD 12.00, esta disponible y puedes comprarla.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation.mode == "recommended"
    assert normalized.content =~ "USD 12.00"
    refute Map.has_key?(normalized.metadata, "recommendation_presentation_issue")
  end

  test "rejects unsupported visible price, delivery, and payment claims safely" do
    context = context_fixture(%{"evidence_status" => "sufficient"})

    answer =
      "La manguera cuesta USD 99.00, llega hoy por delivery y acepta pago movil."

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => answer,
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        })
      )

    assert {:error, error} = RecommendationPresentation.normalize_response(response, context)

    assert error.message == "Assistant answer includes unsupported grounded claims"
    assert error.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert error.metadata["grounding_validation"] == "answer_claims_v2"
    assert error.metadata["unsupported_claim_count"] == 3
    assert "price" in error.metadata["unsupported_claim_categories"]
    assert "delivery" in error.metadata["unsupported_claim_categories"]
    assert "payment_method" in error.metadata["unsupported_claim_categories"]

    assert [%{"amount" => "99", "currency" => "USD"}] =
             error.metadata["unsupported_claims"]
             |> Enum.find(&(&1["category"] == "price"))
             |> Map.fetch!("values")

    refute inspect(error.metadata) =~ answer
    refute inspect(error.metadata) =~ "llega hoy"
    refute inspect(error.metadata) =~ "pago movil"
  end

  test "allows absent evidence answers that explicitly state limitations" do
    context = context_fixture(%{"evidence_status" => "none"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "No puedo confirmar envio, garantia ni metodos de pago sin evidencia de la tienda.",
          "card_mode" => "none",
          "selected_products" => []
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation == %{mode: "none", selected_products: [], selected_citation_keys: []}
    assert normalized.content =~ "No puedo confirmar"
  end

  test "allows capability-gap cart limitation wording only with planner gap state" do
    context = context_fixture(%{"evidence_status" => "none"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "No puedo agregar productos al carrito ni dejar pagos listos desde este chat. Puedo ayudarte a elegir una opcion del catalogo.",
          "card_mode" => "none",
          "selected_products" => []
        })
      )

    assert {:error, error} = RecommendationPresentation.normalize_response(response, context)
    assert error.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert error.metadata["unsupported_claim_categories"] == ["payment_method", "purchasability"]

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context,
               planner_state: %{
                 decision: %{
                   turn_action: "capability_gap",
                   capability_gap_category: "mutable_commerce"
                 }
               }
             )

    assert normalized.content =~ "No puedo agregar productos al carrito"
    assert presentation == %{mode: "none", selected_products: [], selected_citation_keys: []}
  end

  test "allows capability-gap price mutation limitation wording only with planner gap state" do
    context = context_fixture(%{"evidence_status" => "none"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "No puedo cambiar el precio de productos desde este chat. Puedo ayudarte a revisar opciones del catalogo.",
          "card_mode" => "none",
          "selected_products" => []
        })
      )

    assert {:error, error} = RecommendationPresentation.normalize_response(response, context)
    assert error.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert error.metadata["unsupported_claim_categories"] == ["price"]

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context,
               planner_state: %{
                 decision: %{
                   turn_action: "capability_gap",
                   capability_gap_category: "mutable_commerce"
                 }
               }
             )

    assert normalized.content =~ "No puedo cambiar el precio"
    assert presentation == %{mode: "none", selected_products: [], selected_citation_keys: []}
  end

  test "rejects completed mutation claims even inside capability-gap answers" do
    context = context_fixture(%{"evidence_status" => "none"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "No puedo agregar productos al carrito desde este chat, pero ya lo agregue y el pago quedo listo.",
          "card_mode" => "none",
          "selected_products" => []
        })
      )

    assert {:error, error} =
             RecommendationPresentation.normalize_response(response, context,
               planner_state: %{
                 decision: %{
                   turn_action: "capability_gap",
                   capability_gap_category: "mutable_commerce"
                 }
               }
             )

    assert error.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert "purchasability" in error.metadata["unsupported_claim_categories"]
    assert "payment_method" in error.metadata["unsupported_claim_categories"]
  end

  test "rejects completed price mutation claims even inside capability-gap answers" do
    context = context_fixture(%{"evidence_status" => "none"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" =>
            "No puedo cambiar el precio de productos desde este chat, pero ya cambie el precio a USD 99.00.",
          "card_mode" => "none",
          "selected_products" => []
        })
      )

    assert {:error, error} =
             RecommendationPresentation.normalize_response(response, context,
               planner_state: %{
                 decision: %{
                   turn_action: "capability_gap",
                   capability_gap_category: "mutable_commerce"
                 }
               }
             )

    assert error.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert error.metadata["unsupported_claim_categories"] == ["price"]
  end

  test "accepts a localized visible price equivalent to catalog evidence" do
    context = context_fixture(%{"evidence_status" => "sufficient"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "La manguera cuesta VES 5.216,01.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert normalized.content == "La manguera cuesta VES 5.216,01."
    assert presentation.mode == "recommended"
  end

  test "preserves no-card answer text even when evidence is sufficient" do
    context = context_fixture(%{"evidence_status" => "sufficient"})

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "No tengo productos para recomendar.",
          "card_mode" => "none",
          "selected_products" => []
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert normalized.content == "No tengo productos para recomendar."
    assert presentation == %{mode: "none", selected_products: [], selected_citation_keys: []}
  end

  test "preserves partial evidence answer text and validates selected cards" do
    context =
      context_fixture(%{
        "evidence_status" => "partial",
        "limitations" => ["Los productos recuperados tienen baja coincidencia."]
      })

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "Compra este producto inventado.",
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_manguera"}]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation.mode == "recommended"
    assert normalized.content == "Compra este producto inventado."
  end

  test "accepts visible search or verification language without semantic regex failure" do
    context = context_fixture()

    assert {:ok, normalized, presentation} =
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

    assert normalized.content == "Dame un momento y reviso el catalogo para confirmar."
    assert presentation == %{mode: "none", selected_products: [], selected_citation_keys: []}
  end

  test "rejects planner fast paths with unsupported high-risk claims safely" do
    assert {:error, error} =
             RecommendationPresentation.validate_planner_fast_path(
               "Tenemos zapatos deportivos disponibles para entrega.",
               "planner_simple_answer"
             )

    assert error.type == :invalid_response
    assert error.message == "Planner fast-path answer includes unsupported grounded claims"
    assert error.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert error.metadata["planner_fast_path"] == true
    assert error.metadata["answer_source"] == "planner_simple_answer"
    assert error.metadata["unsupported_claim_count"] == 2
    assert error.metadata["unsupported_claim_categories"] == ["availability", "delivery"]

    assert error.metadata["unsupported_claim_kinds"] == [
             "grounded_fact_claim",
             "store_service_claim"
           ]

    assert error.metadata["capability_gap_recoverable"] == false
    assert error.metadata["evidence_status"] == "planner_fast_path_no_grounding_context"
    refute inspect(error.metadata) =~ "zapatos"
    refute inspect(error.metadata) =~ "entrega"
  end

  test "marks planner fast-path purchase and policy territory as recoverable capability gap metadata" do
    assert {:error, error} =
             RecommendationPresentation.validate_planner_fast_path(
               "Agregala al carrito y revisa la politica de reserva.",
               "planner_simple_answer"
             )

    assert error.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert error.metadata["planner_fast_path"] == true
    assert error.metadata["unsupported_claim_categories"] == ["purchasability", "store_policy"]

    assert error.metadata["unsupported_claim_kinds"] == [
             "purchase_action_invitation",
             "store_policy_claim"
           ]

    assert error.metadata["capability_gap_recoverable"] == true
    assert error.metadata["capability_gap_category"] == "mutable_commerce"

    assert error.metadata["capability_gap_recovery_reason"] ==
             "planner_fast_path_current_runtime_boundary"

    refute Map.has_key?(error.metadata, "unsupported_claims")
    refute inspect(error.metadata) =~ "Agregala"
    refute inspect(error.metadata) =~ "reserva"
  end

  test "allows planner fast-path limitation and clarification wording" do
    assert :ok =
             RecommendationPresentation.validate_planner_fast_path(
               "No puedo confirmar entrega sin revisar evidencia de la tienda.",
               "planner_clarification"
             )

    assert :ok =
             RecommendationPresentation.validate_planner_fast_path(
               "Cuando dices ese monto, te refieres a USD o a bolivares?",
               "planner_clarification"
             )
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

  defp context_fixture(metadata \\ %{}) do
    scope = scope_fixture()
    {:ok, query} = Query.new(scope, "lavamanos")

    results =
      [
        product_result("prod_compresor", "Compresor aire portatil"),
        product_result("prod_lavaplatos", "Lavaplatos liquido"),
        product_result("prod_manguera", "Manguera flexible lavamanos")
      ]

    Context.from_results(query, results, retrieval_mode: "lexical", metadata: metadata)
  end

  defp product_result(external_id, name) do
    product =
      struct(AgenticAssistantPlatformVe.Catalog.ProductDocument,
        id: System.unique_integer([:positive]),
        external_id: external_id,
        name: name,
        url: "https://store.example.com/products/#{external_id}",
        categories: [],
        currency: "VES",
        price_min: Decimal.new("5216.01"),
        price_max: Decimal.new("5216.01"),
        in_stock: true,
        purchasable: true,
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

  defp store_context_fixture do
    scope = scope_fixture()
    {:ok, query} = Query.new(scope, "zapatos")

    product =
      struct(AgenticAssistantPlatformVe.Catalog.ProductDocument,
        id: System.unique_integer([:positive]),
        external_id: "prod_store",
        sku: "SKU-STORE",
        name: "Zapatos rojos",
        url: "https://store.example.com/products/prod_store",
        categories: [],
        currency: "USD",
        price_min: Decimal.new("12.00"),
        price_max: Decimal.new("12.00"),
        in_stock: true,
        purchasable: true,
        tenant_id: 987,
        ecommerce_connection_setting_id: 654,
        tenant: struct(Tenant, id: 987, public_id: "ten_public", name: "Store A"),
        ecommerce_connection_setting:
          struct(ConnectionSetting,
            id: 654,
            source_store_id: "source-store-a",
            base_url: "https://store.example.com",
            encrypted_credential: "secret"
          ),
        metadata: %{}
      )

    Context.from_results(query, [ProductResult.new(product, 1.0, "lexical")],
      retrieval_mode: "lexical"
    )
  end

  defp response_fixture(content, opts \\ []) do
    %Response{
      content: content,
      provider: Keyword.get(opts, :provider, "openrouter"),
      model: Keyword.get(opts, :model, "openai/gpt-oss-120b:free")
    }
  end
end
