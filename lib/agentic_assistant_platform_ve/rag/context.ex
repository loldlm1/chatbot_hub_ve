defmodule AgenticAssistantPlatformVe.RAG.Context do
  alias AgenticAssistantPlatformVe.Chat.PromptXml
  alias AgenticAssistantPlatformVe.RAG.Citation
  alias AgenticAssistantPlatformVe.RAG.Citations
  alias AgenticAssistantPlatformVe.RAG.ProductResult
  alias AgenticAssistantPlatformVe.RAG.Query

  @enforce_keys [:query, :results, :citations, :retrieval_mode, :live_facts_status]
  defstruct [
    :query,
    :trace_public_id,
    :prompt_text,
    results: [],
    citations: [],
    retrieval_mode: "none",
    live_facts_status: "skipped",
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          query: Query.t(),
          results: [ProductResult.t()],
          citations: [Citation.t()],
          retrieval_mode: String.t(),
          live_facts_status: String.t(),
          trace_public_id: String.t() | nil,
          prompt_text: String.t() | nil,
          metadata: map()
        }

  def empty(%Query{} = query, metadata \\ %{}) do
    %__MODULE__{
      query: query,
      results: [],
      citations: [],
      retrieval_mode: "none",
      live_facts_status: "skipped",
      prompt_text: "",
      metadata: metadata
    }
  end

  def from_results(%Query{} = query, results, opts \\ []) when is_list(results) do
    results = Citations.assign(results)
    citations = Enum.map(results, &Citation.from_result/1)
    retrieval_mode = Keyword.get(opts, :retrieval_mode, "lexical")
    live_facts_status = Keyword.get(opts, :live_facts_status, "skipped")

    %__MODULE__{
      query: query,
      results: results,
      citations: citations,
      retrieval_mode: retrieval_mode,
      live_facts_status: live_facts_status,
      prompt_text: prompt_text(results, citations, live_facts_status),
      metadata: Keyword.get(opts, :metadata, %{})
    }
  end

  def merge_results(%__MODULE__{} = context, extra_results, opts \\ [])
      when is_list(extra_results) do
    retrieval_mode = Keyword.get(opts, :retrieval_mode, "tool")
    live_facts_status = Keyword.get(opts, :live_facts_status, context.live_facts_status)
    metadata = Map.merge(context.metadata || %{}, Keyword.get(opts, :metadata, %{}))

    merged_results =
      context.results
      |> Kernel.++(extra_results)
      |> dedupe_results()
      |> Enum.take(context.query.top_k)

    context.query
    |> from_results(merged_results,
      retrieval_mode: merge_retrieval_mode(context.retrieval_mode, retrieval_mode),
      live_facts_status: live_facts_status,
      metadata: metadata
    )
    |> with_trace(context.trace_public_id)
  end

  def with_live_facts(%__MODULE__{} = context, results, status) when is_list(results) do
    results = Citations.assign(results)
    citations = Enum.map(results, &Citation.from_result/1)

    %{
      context
      | results: results,
        citations: citations,
        live_facts_status: status,
        prompt_text: prompt_text(results, citations, status)
    }
  end

  def with_trace(%__MODULE__{} = context, public_id) do
    %{context | trace_public_id: public_id}
  end

  def grounding_metadata(%__MODULE__{} = context) do
    %{
      "retrieval_mode" => context.retrieval_mode,
      "live_facts_status" => context.live_facts_status,
      "trace_public_id" => context.trace_public_id,
      "citations" => Citations.to_public_maps(context.citations)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == [] end)
    |> Map.new()
  end

  def trace_items(%__MODULE__{} = context) do
    context.results
    |> Enum.zip(context.citations)
    |> Enum.map(fn {result, citation} ->
      %{
        "citation_key" => citation.key,
        "external_id" => result.product.external_id,
        "sku" => result.product.sku,
        "score" => Float.round(result.score, 6),
        "retrieval_mode" => result.retrieval_mode,
        "facts_source" => citation.facts_source,
        "tenant_public_id" => tenant_public_id(result.product),
        "tenant_name" => tenant_name(result.product),
        "source_store_id" => source_store_id(result.product),
        "url_present" => not is_nil(citation.url),
        "chunk_key" => result.chunk && result.chunk.chunk_key,
        "chunk_kind" => result.chunk && result.chunk.chunk_kind,
        "scores" => result.scores
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()
    end)
  end

  defp prompt_text([], _citations, _live_facts_status), do: ""

  defp prompt_text(results, citations, live_facts_status) do
    products =
      results
      |> Enum.zip(citations)
      |> Enum.map(fn {result, citation} ->
        product = result.product

        %{
          "citation_key" => citation.key,
          "title" => one_line(product.name),
          "external_id" => product.external_id,
          "sku" => product.sku,
          "url" => citation.url,
          "chunk" => result.chunk_content,
          "description" => product.description,
          "categories" => product.categories || [],
          "tenant_public_id" => tenant_public_id(product),
          "tenant_name" => tenant_name(product),
          "store_name" => citation.store_name,
          "source_label" => citation.source_label,
          "source_store_id" => source_store_id(product),
          "price" => citation.price,
          "currency" => citation.currency,
          "reference_price" => reference_price_text(citation),
          "exchange_rate" => exchange_rate_text(citation),
          "exchange_rate_updated_at" => citation.exchange_rate_updated_at,
          "price_updated_at" => citation.price_updated_at,
          "in_stock" => citation.in_stock,
          "purchasable" => citation.purchasable,
          "facts_source" => citation.facts_source || "catalog"
        }
        |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
        |> Map.new()
      end)

    """
    #{PromptXml.render("retrieved_products_context", %{"products" => products, "live_facts_status" => live_facts_status}, item_tags: %{"categories" => "category", "products" => "product"})}
    #{PromptXml.rules("retrieved_products_usage_policy", ["Las claves de cita identifican productos para el sistema; no las muestres al cliente.", "Recomienda solo productos recuperados que sean pertinentes.", "No inventes disponibilidad, precio ni politicas.", "Usa tarjetas recommended solo si recomiendas productos concretos.", "Usa tarjetas related solo si ofreces alternativas utiles no exactas.", "Usa none si no hay producto adecuado o solo pides aclaracion.", "Selecciona tarjetas por external_id y/o SKU de productos realmente presentados, en el mismo orden en que deben mostrarse; no selecciones productos cuando uses none."])}
    """
    |> String.trim()
  end

  defp dedupe_results(results) do
    results
    |> Enum.reduce(%{}, fn %ProductResult{} = result, acc ->
      key = product_key(result)

      Map.update(acc, key, result, fn existing ->
        if result.score > existing.score do
          %{
            result
            | retrieval_mode: merge_retrieval_mode(existing.retrieval_mode, result.retrieval_mode)
          }
        else
          %{
            existing
            | retrieval_mode: merge_retrieval_mode(existing.retrieval_mode, result.retrieval_mode)
          }
        end
      end)
    end)
    |> Map.values()
    |> Enum.sort_by(fn %ProductResult{} = result ->
      {-result.score, result.product.name, result.product.id}
    end)
  end

  defp product_key(%ProductResult{product: product}) do
    product.external_id || product.sku || product.id
  end

  defp merge_retrieval_mode(nil, new), do: new
  defp merge_retrieval_mode(existing, nil), do: existing
  defp merge_retrieval_mode(existing, new) when existing == new, do: existing
  defp merge_retrieval_mode("none", new), do: new
  defp merge_retrieval_mode(existing, "none"), do: existing
  defp merge_retrieval_mode(existing, new), do: "#{existing}+#{new}"

  defp reference_price_text(%{reference_currency: currency, reference_price: price})
       when is_binary(currency) and is_binary(price),
       do: "#{currency} #{price}"

  defp reference_price_text(_citation), do: nil

  defp exchange_rate_text(%{
         currency: currency,
         reference_currency: reference_currency,
         exchange_rate: rate
       })
       when is_binary(currency) and is_binary(reference_currency) and is_binary(rate),
       do: "#{currency} #{rate} por #{reference_currency} 1"

  defp exchange_rate_text(%{reference_currency: reference_currency, exchange_rate: rate})
       when is_binary(reference_currency) and is_binary(rate),
       do: "#{rate} por #{reference_currency} 1"

  defp exchange_rate_text(_citation), do: nil

  defp one_line(value) do
    value
    |> to_string()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp tenant_public_id(%{tenant: %{public_id: public_id}}) when is_binary(public_id),
    do: public_id

  defp tenant_public_id(_product), do: nil

  defp tenant_name(%{tenant: %{name: name}}) when is_binary(name), do: one_line(name)
  defp tenant_name(_product), do: nil

  defp source_store_id(%{ecommerce_connection_setting: %{source_store_id: source_store_id}})
       when is_binary(source_store_id) and source_store_id != "",
       do: source_store_id

  defp source_store_id(_product), do: nil
end
