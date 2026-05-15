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
          "selected_citation_keys" => ["P3", "P1"]
        })
      )

    assert {:ok, normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert normalized.content == "La manguera flexible lavamanos es la opcion mas adecuada."
    assert presentation == %{mode: "recommended", selected_citation_keys: ["P3", "P1"]}

    public_grounding =
      RecommendationPresentation.public_grounding_metadata(context, presentation)

    assert public_grounding["presentation"] == %{"mode" => "recommended"}

    assert Enum.map(public_grounding["citations"], & &1["title"]) == [
             "Manguera flexible lavamanos",
             "Compresor aire portatil"
           ]

    refute inspect(public_grounding) =~ "\"P3\""
    refute inspect(public_grounding) =~ "\"P1\""
  end

  test "degrades invalid or unsupported selected keys to no public cards" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "Puedo ayudarte a revisar opciones.",
          "card_mode" => "recommended",
          "selected_citation_keys" => ["P9"]
        })
      )

    assert {:ok, _normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation == %{mode: "none", selected_citation_keys: []}

    assert RecommendationPresentation.public_grounding_metadata(context, presentation) == %{
             "retrieval_mode" => "lexical",
             "live_facts_status" => "skipped",
             "presentation" => %{"mode" => "none"}
           }
  end

  test "keeps no-match answers card-free even when RAG found candidates" do
    context = context_fixture()

    response =
      response_fixture(
        Jason.encode!(%{
          "answer_text" => "No dispongo de un producto adecuado para esa reparacion.",
          "card_mode" => "none",
          "selected_citation_keys" => ["P1"]
        })
      )

    assert {:ok, _normalized, presentation} =
             RecommendationPresentation.normalize_response(response, context)

    assert presentation == %{mode: "none", selected_citation_keys: []}

    refute Map.has_key?(
             RecommendationPresentation.public_grounding_metadata(context, presentation),
             "citations"
           )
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
        categories: []
      )

    ProductResult.new(product, 1.0, "lexical")
  end

  defp response_fixture(content) do
    %Response{
      content: content,
      provider: "openrouter",
      model: "openai/gpt-oss-120b:free"
    }
  end
end
