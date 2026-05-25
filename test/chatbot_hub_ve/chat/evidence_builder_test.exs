defmodule ChatbotHubVe.Chat.EvidenceBuilderTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Catalog.ProductDocument
  alias ChatbotHubVe.Chat.EvidenceBuilder
  alias ChatbotHubVe.RAG.Context
  alias ChatbotHubVe.RAG.ProductResult
  alias ChatbotHubVe.RAG.Query

  test "marks low-scoring product evidence as partial instead of sufficient" do
    scope = scope_fixture()
    {:ok, query} = Query.new(scope, "regalo especifico")

    context =
      Context.from_results(query, [
        ProductResult.new(product("prod_1", "Producto generico"), 0.1, "lexical")
      ])

    decision = %{
      completion_mode: "needs_evidence",
      catalog_intent: "product_recommendation",
      normalized_query: "regalo especifico",
      tool_plan: [],
      ranking_strategy: "relevance",
      required_evidence: ["product_match"],
      price_filter: nil
    }

    assert {:ok, result} = EvidenceBuilder.build(scope, context, decision)
    assert result.tools_evidence["evidence_status"] == "partial"

    assert "Los productos recuperados tienen baja coincidencia con la solicitud." in result.tools_evidence[
             "limitations"
           ]
  end

  defp product(external_id, name) do
    struct(ProductDocument,
      id: System.unique_integer([:positive]),
      external_id: external_id,
      name: name,
      catalog_status: "active",
      source_status: "active",
      searchable_text: name,
      provider_updated_at: DateTime.utc_now(:second),
      price_min: Decimal.new("1.00"),
      price_max: Decimal.new("1.00"),
      source_checksum: external_id,
      last_seen_at: DateTime.utc_now(:second),
      synced_at: DateTime.utc_now(:second),
      embedding_status: "ready",
      metadata: %{}
    )
  end
end
