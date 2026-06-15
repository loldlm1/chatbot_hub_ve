defmodule AgenticAssistantPlatformVe.RAG.Citations do
  alias AgenticAssistantPlatformVe.RAG.Citation
  alias AgenticAssistantPlatformVe.RAG.ProductResult

  def assign(results) when is_list(results) do
    results
    |> Enum.with_index(1)
    |> Enum.map(fn {%ProductResult{} = result, index} ->
      ProductResult.with_citation_key(result, "P#{index}")
    end)
  end

  def build(results) when is_list(results) do
    results
    |> assign()
    |> Enum.map(&Citation.from_result/1)
  end

  def to_public_maps(citations) when is_list(citations) do
    Enum.map(citations, &Citation.to_map/1)
  end
end
