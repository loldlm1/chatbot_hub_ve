defmodule AgenticAssistantPlatformVe.RAG.ProductResult do
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact

  @enforce_keys [:product, :score, :retrieval_mode]
  defstruct [
    :product,
    :score,
    :retrieval_mode,
    :citation_key,
    :live_fact,
    :chunk,
    :chunk_content,
    scores: %{}
  ]

  @type t :: %__MODULE__{
          product: struct(),
          score: number(),
          retrieval_mode: String.t(),
          citation_key: String.t() | nil,
          live_fact: LiveFact.t() | nil,
          chunk: struct() | nil,
          chunk_content: String.t() | nil,
          scores: map()
        }

  def new(%ProductDocument{} = product, score, retrieval_mode, opts \\ []) do
    %__MODULE__{
      product: product,
      score: normalize_score(score),
      retrieval_mode: to_string(retrieval_mode),
      chunk: Keyword.get(opts, :chunk),
      chunk_content: Keyword.get(opts, :chunk_content),
      scores: Keyword.get(opts, :scores, %{})
    }
  end

  def with_citation_key(%__MODULE__{} = result, key), do: %{result | citation_key: key}

  def with_live_fact(%__MODULE__{} = result, %LiveFact{} = live_fact),
    do: %{result | live_fact: live_fact}

  def with_live_fact(%__MODULE__{} = result, nil), do: result

  defp normalize_score(%Decimal{} = score), do: Decimal.to_float(score)
  defp normalize_score(score) when is_float(score), do: score
  defp normalize_score(score) when is_integer(score), do: score * 1.0
  defp normalize_score(_score), do: 0.0
end
