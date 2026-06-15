defmodule AgenticAssistantPlatformVe.RAG.ScorerTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.RAG.Scorer

  test "score/2 combines dense, sparse, business, and stock signals" do
    product =
      product_document(
        id: 1,
        name: "Zapatos rojos",
        popularity_score: Decimal.new("0.8"),
        in_stock: true
      )

    chunk = %Chunk{id: 10, content: "Zapatos rojos deportivos", chunk_key: "c1"}

    assert [result] =
             Scorer.score(
               [
                 %{
                   chunk: chunk,
                   product: product,
                   dense_score: 0.9,
                   sparse_score: 0.7,
                   retrieval_mode: "hybrid"
                 }
               ],
               retrieval_weights: %{
                 dense: 0.55,
                 sparse: 0.30,
                 business: 0.10,
                 freshness_stock: 0.05
               }
             )

    assert result.score > 0.8
    assert result.chunk == chunk
    assert result.chunk_content == "Zapatos rojos deportivos"
    assert result.scores["dense"] == 0.9
    assert result.retrieval_mode == "hybrid"
  end

  test "score/2 limits chunks per product" do
    product = product_document(id: 1, name: "Zapatos")

    entries =
      for id <- 1..3 do
        %{
          chunk: %Chunk{id: id, content: "chunk #{id}", chunk_key: "c#{id}"},
          product: product,
          dense_score: 1.0 - id / 10,
          sparse_score: 0.0,
          retrieval_mode: "vector"
        }
      end

    assert [_result] = Scorer.score(entries, max_chunks_per_product: 1)
  end

  defp product_document(attrs) do
    struct!(
      ProductDocument,
      Enum.into(attrs, %{
        external_id: "prod_#{attrs[:id]}",
        provider_updated_at: DateTime.utc_now(:second)
      })
    )
  end
end
