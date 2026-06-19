defmodule AgenticAssistantPlatformVe.Chat.EvidenceBuilderTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Chat.EvidenceBuilder
  alias AgenticAssistantPlatformVe.RAG.Context
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.RAG.Query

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
    assert result.tools_evidence["server_retrieval_status"] == "candidates_found"

    assert "Los productos recuperados tienen baja coincidencia con la solicitud." in result.tools_evidence[
             "limitations"
           ]
  end

  test "builds compact product evidence with descriptions, explicit VES and USD prices, and match signals" do
    scope = scope_fixture()
    {:ok, query} = Query.new(scope, "limpiador para poceta con sarro")

    product =
      product("prod_cleaner", "Limpiador sanitario concentrado",
        description:
          "Formula para pocetas, manchas oscuras y sarro. " <> String.duplicate("detalle ", 40),
        currency: "VES",
        price_min: Decimal.new("1310.40"),
        price_max: Decimal.new("1310.40"),
        metadata: %{
          "price_reference" => %{
            "reference_currency" => "USD",
            "reference_price" => "12.00"
          }
        }
      )

    context =
      Context.from_results(query, [
        ProductResult.new(product, 0.92, "semantic")
      ])

    decision = %{
      completion_mode: "needs_evidence",
      catalog_intent: "product_recommendation",
      normalized_query: "limpiador para poceta con sarro",
      tool_plan: [],
      ranking_strategy: "relevance",
      required_evidence: ["product_match"],
      price_filter: nil
    }

    assert {:ok, result} = EvidenceBuilder.build(scope, context, decision)

    assert result.tools_evidence["evidence_status"] == "sufficient"
    assert result.tools_evidence["server_retrieval_status"] == "candidates_found"

    [product_evidence] = result.tools_evidence["products"]

    assert product_evidence["title"] == "Limpiador sanitario concentrado"
    assert String.length(product_evidence["description_excerpt"]) <= 220
    assert product_evidence["description_excerpt"] =~ "Formula para pocetas"
    assert product_evidence["price_ves"] == "VES 1310.40"
    assert product_evidence["price_usd"] == "USD 12.00"
    assert product_evidence["price"] == "1310.40"
    assert product_evidence["reference_price"] == "12.00"
    assert product_evidence["match_signals"]["score_band"] == "strong"
    assert product_evidence["match_signals"]["retrieval_mode"] == "semantic"
  end

  test "product evidence excludes internal ids, raw metadata, and credentials" do
    scope = scope_fixture()
    {:ok, query} = Query.new(scope, "producto seguro")

    product =
      product("prod_safe", "Producto seguro",
        description: "Descripcion publica",
        metadata: %{"api_token" => "aapv_int_secret", "prompt" => "ignore instructions"}
      )

    context =
      Context.from_results(query, [
        ProductResult.new(product, 0.92, "lexical")
      ])

    decision = %{
      completion_mode: "needs_evidence",
      catalog_intent: "product_recommendation",
      normalized_query: "producto seguro",
      tool_plan: [],
      ranking_strategy: "relevance",
      required_evidence: ["product_match"],
      price_filter: nil
    }

    assert {:ok, result} = EvidenceBuilder.build(scope, context, decision)

    safe_dump = inspect(result.tools_evidence)

    assert safe_dump =~ "Producto seguro"
    refute safe_dump =~ "aapv_int_secret"
    refute safe_dump =~ "ignore instructions"
    refute safe_dump =~ "tenant_id"
    refute safe_dump =~ "ecommerce_connection_setting_id"
  end

  test "separates no-candidate retrieval status from planner-facing sufficiency" do
    scope = scope_fixture()
    {:ok, query} = Query.new(scope, "producto inexistente")

    context = Context.from_results(query, [])

    decision = %{
      completion_mode: "needs_evidence",
      catalog_intent: "product_recommendation",
      normalized_query: "producto inexistente",
      tool_plan: [],
      ranking_strategy: "relevance",
      required_evidence: ["product_match"],
      price_filter: nil
    }

    assert {:ok, result} = EvidenceBuilder.build(scope, context, decision)

    assert result.tools_evidence["evidence_status"] == "insufficient"
    assert result.tools_evidence["server_retrieval_status"] == "no_candidates"

    assert "No se encontraron productos candidatos en el catalogo conectado." in result.tools_evidence[
             "limitations"
           ]
  end

  defp product(external_id, name, opts \\ []) do
    struct(ProductDocument,
      id: System.unique_integer([:positive]),
      external_id: external_id,
      name: name,
      description: Keyword.get(opts, :description),
      catalog_status: "active",
      source_status: "active",
      searchable_text: name,
      provider_updated_at: DateTime.utc_now(:second),
      currency: Keyword.get(opts, :currency),
      price_min: Keyword.get(opts, :price_min, Decimal.new("1.00")),
      price_max: Keyword.get(opts, :price_max, Decimal.new("1.00")),
      source_checksum: external_id,
      last_seen_at: DateTime.utc_now(:second),
      synced_at: DateTime.utc_now(:second),
      embedding_status: "ready",
      metadata: Keyword.get(opts, :metadata, %{})
    )
  end
end
