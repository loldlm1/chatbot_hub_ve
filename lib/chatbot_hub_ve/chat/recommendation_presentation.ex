defmodule ChatbotHubVe.Chat.RecommendationPresentation do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.RAG.Citation
  alias ChatbotHubVe.RAG.Context, as: RAGContext

  @modes ~w(none related recommended)
  @max_cards 5
  @contract_metadata_key "recommendation_presentation"
  @contract_issue_metadata_key "recommendation_presentation_issue"
  @public_card_fields ~w(
    title
    url
    image_url
    currency
    price
    reference_currency
    reference_price
    exchange_rate
    exchange_rate_updated_at
    price_updated_at
    in_stock
    available
    purchasable
  )

  @type t :: %{
          required(:mode) => String.t(),
          required(:selected_products) => [map()]
        }

  def response_format do
    %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => "assistant_answer",
        "strict" => true,
        "schema" => %{
          "type" => "object",
          "additionalProperties" => false,
          "properties" => %{
            "answer_text" => %{
              "type" => "string",
              "description" =>
                "Respuesta visible al cliente en espanol. No puede estar vacia; si falta evidencia suficiente, explica la limitacion y pide el dato minimo util. Cuando hay catalog_evidence suficiente, el backend puede reemplazar el texto por una respuesta renderizada desde evidencia. No uses HTML, tablas, enlaces, encabezados Markdown, claves de cita, external_id, SKU ni IDs internos."
            },
            "card_mode" => %{
              "type" => "string",
              "enum" => @modes,
              "description" =>
                "none si no hay producto adecuado, related para alternativas, recommended para recomendaciones exactas."
            },
            "selected_products" => %{
              "type" => "array",
              "maxItems" => @max_cards,
              "items" => %{
                "type" => "object",
                "additionalProperties" => false,
                "properties" => %{
                  "external_id" => %{"type" => "string"},
                  "sku" => %{"type" => "string"}
                }
              },
              "description" =>
                "Productos realmente presentados, en el mismo orden de la respuesta. Usa external_id y/o sku del contexto recuperado."
            },
            "status" => %{
              "type" => "string",
              "enum" => ["answer", "needs_tool"],
              "description" =>
                "answer para respuesta final. needs_tool solo si falta una herramienta read-only antes de responder."
            },
            "tool_request" => %{
              "type" => "object",
              "additionalProperties" => false,
              "properties" => %{
                "tool" => %{"type" => "string", "enum" => ["search_products"]},
                "arguments" => %{
                  "type" => "object",
                  "additionalProperties" => false,
                  "properties" => %{
                    "query" => %{"type" => "string"},
                    "limit" => %{"type" => "integer"}
                  },
                  "required" => ["query"]
                }
              },
              "required" => ["tool", "arguments"],
              "description" =>
                "Solicitud interna de una sola herramienta cuando status=needs_tool. No es visible al cliente."
            }
          },
          "required" => ["answer_text", "card_mode", "selected_products"]
        }
      }
    }
  end

  def normalize_response(%Response{tool_calls: [_ | _]} = response, _context),
    do: {:ok, response, none()}

  def normalize_response(%Response{} = response, context) do
    with {:ok, answer_text, requested_presentation} <- answer_parts(response),
         {presentation, presentation_issue} <-
           validate_presentation(requested_presentation, context),
         {:ok, answer_text, presentation, presentation_issue} <-
           grounded_answer(answer_text, presentation, presentation_issue, context) do
      metadata =
        (response.metadata || %{})
        |> Map.put(@contract_metadata_key, internal_map(presentation))
        |> maybe_put_contract_issue(contract_issue([presentation_issue]))

      {:ok,
       %{
         response
         | content: answer_text,
           metadata: metadata
       }, presentation}
    end
  end

  def validate_planner_fast_path(answer_text, _source) when is_binary(answer_text) do
    with {:ok, _answer_text} <- normalize_answer_text(answer_text) do
      :ok
    end
  end

  def validate_planner_fast_path(_answer_text, _source),
    do:
      {:error,
       invalid_contract_error("Planner fast-path answer is invalid", "invalid_fast_path_answer")}

  def public_grounding_metadata(nil, _presentation), do: %{}

  def public_grounding_metadata(%RAGContext{} = context, presentation) do
    citations = selected_citations(context, presentation)

    %{
      "retrieval_mode" => context.retrieval_mode,
      "live_facts_status" => context.live_facts_status,
      "trace_public_id" => context.trace_public_id,
      "presentation" => %{"mode" => presentation.mode},
      "citations" => Enum.map(citations, &public_card_map/1)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == [] end)
    |> Map.new()
  end

  def none, do: %{mode: "none", selected_products: [], selected_citation_keys: []}

  defp answer_parts(%Response{metadata: metadata, content: content} = response)
       when is_map(metadata) do
    case metadata[@contract_metadata_key] do
      %{} = presentation ->
        answer_from_metadata(content, presentation)

      _other ->
        answer_from_content(response)
    end
  end

  defp answer_parts(%Response{} = response), do: answer_from_content(response)

  defp answer_from_metadata(content, presentation) do
    with {:ok, answer_text} <- normalize_answer_text(content) do
      {:ok, answer_text, requested_presentation(presentation)}
    end
  end

  defp answer_from_content(%Response{provider: provider, content: content})
       when provider in ["openrouter", "cerebras"] do
    with {:ok, %{} = envelope} <- decode_envelope(content),
         :ok <- validate_required_contract_fields(envelope),
         {:ok, answer_text} <- normalize_answer_text(envelope["answer_text"]) do
      {:ok, answer_text, requested_presentation(envelope)}
    end
  end

  defp answer_from_content(%Response{content: content}) do
    with {:ok, answer_text} <- normalize_answer_text(content) do
      {:ok, answer_text, none()}
    end
  end

  defp normalize_answer_text(content) when is_binary(content) do
    case String.trim(content) do
      "" ->
        {:error, invalid_contract_error("Assistant answer text is missing", "blank_answer_text")}

      answer_text ->
        {:ok, answer_text}
    end
  end

  defp normalize_answer_text(_content),
    do:
      {:error, invalid_contract_error("Assistant answer text is invalid", "invalid_answer_text")}

  defp decode_envelope(content) when is_binary(content) do
    case Jason.decode(content) do
      {:ok, %{} = envelope} ->
        {:ok, envelope}

      _other ->
        {:error,
         invalid_contract_error("Assistant answer contract is invalid JSON", "invalid_json")}
    end
  end

  defp decode_envelope(_content),
    do:
      {:error,
       invalid_contract_error("Assistant answer contract is invalid JSON", "invalid_json")}

  defp validate_required_contract_fields(%{
         "answer_text" => _answer_text,
         "card_mode" => _card_mode,
         "selected_products" => _selected_products
       }),
       do: :ok

  defp validate_required_contract_fields(%{
         "answer_text" => _answer_text,
         "card_mode" => _card_mode,
         "selected_citation_keys" => _selected_citation_keys
       }),
       do: :ok

  defp validate_required_contract_fields(_envelope),
    do:
      {:error,
       invalid_contract_error(
         "Assistant answer contract is missing required fields",
         "missing_required_fields"
       )}

  defp requested_presentation(source) when is_map(source) do
    %{
      mode: source["card_mode"] || source[:card_mode] || source["mode"] || source[:mode],
      selected_products: source["selected_products"] || source[:selected_products] || [],
      selected_citation_keys:
        source["selected_citation_keys"] || source[:selected_citation_keys] || []
    }
  end

  defp validate_presentation(
         %{mode: "none", selected_products: [], selected_citation_keys: []},
         _context
       ),
       do: {none(), nil}

  defp validate_presentation(%{mode: "none"}, _context),
    do: {none(), "invalid_presentation_keys"}

  defp validate_presentation(
         %{mode: mode, selected_products: products, selected_citation_keys: keys},
         %RAGContext{} = context
       )
       when mode in ["related", "recommended"] and is_list(products) and is_list(keys) do
    cond do
      products != [] ->
        validate_selected_products(mode, products, context)

      keys != [] ->
        validate_legacy_citation_keys(mode, keys, context)

      true ->
        {none(), "invalid_presentation_keys"}
    end
  end

  defp validate_presentation(_presentation, _context), do: {none(), "invalid_presentation_keys"}

  defp validate_selected_products(mode, products, %RAGContext{} = context) do
    selected =
      products
      |> normalize_selected_products()
      |> Enum.map(&citation_by_identity(context, &1))
      |> Enum.filter(&match?(%Citation{}, &1))
      |> uniq_citations()
      |> Enum.take(@max_cards)

    if selected != [] do
      {presentation_from_citations(mode, selected), nil}
    else
      {none(), "invalid_presentation_products"}
    end
  end

  defp grounded_answer(answer_text, presentation, presentation_issue, %RAGContext{} = context) do
    case evidence_status(context) do
      "sufficient" ->
        grounded_sufficient_answer(presentation, presentation_issue, context)

      status when status in ["partial", "insufficient"] ->
        {:ok, insufficient_answer(context), none(), nil}

      _status ->
        {:ok, answer_text, presentation, presentation_issue}
    end
  end

  defp grounded_answer(answer_text, presentation, presentation_issue, _context),
    do: {:ok, answer_text, presentation, presentation_issue}

  defp grounded_sufficient_answer(%{selected_products: [_ | _]} = presentation, nil, context) do
    {:ok, render_selected_products(context, presentation), presentation, nil}
  end

  defp grounded_sufficient_answer(_presentation, _presentation_issue, _context) do
    {:error,
     invalid_contract_error(
       "Assistant answer did not select grounded evidence products",
       "missing_grounded_selection"
     )}
  end

  defp evidence_status(%RAGContext{metadata: metadata}) when is_map(metadata) do
    metadata["evidence_status"]
  end

  defp evidence_status(_context), do: nil

  defp render_selected_products(%RAGContext{} = context, presentation) do
    citations = selected_citations(context, presentation)

    intro =
      case presentation.mode do
        "related" -> "Estas opciones relacionadas son las mas utiles con la evidencia disponible:"
        _mode -> "Estas opciones son las mas adecuadas con la evidencia disponible:"
      end

    product_lines =
      citations
      |> Enum.map(fn citation -> "- #{product_sentence(citation)}" end)
      |> Enum.join("\n")

    [intro, product_lines]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
  end

  defp product_sentence(%Citation{} = citation) do
    [
      citation.title,
      price_sentence(citation),
      availability_sentence(citation)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" - ")
  end

  defp price_sentence(%Citation{} = citation) do
    visible =
      case {citation.currency, citation.price} do
        {currency, price}
        when is_binary(currency) and currency != "" and is_binary(price) and price != "" ->
          "#{currency} #{price}"

        _other ->
          nil
      end

    reference =
      case {citation.reference_currency, citation.reference_price} do
        {currency, price}
        when is_binary(currency) and currency != "" and is_binary(price) and price != "" ->
          "ref. #{currency} #{price}"

        _other ->
          nil
      end

    [visible, reference]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      values -> "precio #{Enum.join(values, ", ")}"
    end
  end

  defp availability_sentence(%Citation{} = citation) do
    cond do
      true in [citation.available, citation.purchasable, citation.in_stock] ->
        "disponible segun evidencia conectada"

      false in [citation.available, citation.purchasable, citation.in_stock] ->
        "disponibilidad limitada o no confirmada"

      true ->
        nil
    end
  end

  defp insufficient_answer(%RAGContext{} = context) do
    limitation =
      context.metadata
      |> Map.get("limitations", [])
      |> List.wrap()
      |> Enum.find(&is_binary/1)

    [
      "No tengo evidencia suficiente del catalogo conectado para recomendar sin inventar.",
      limitation,
      "Puedes darme un dato mas especifico para buscar mejor?"
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
  end

  defp validate_legacy_citation_keys(mode, keys, %RAGContext{} = context) do
    selected =
      keys
      |> normalize_citation_keys()
      |> Enum.map(&citation_by_key(context, &1))
      |> Enum.filter(&match?(%Citation{}, &1))
      |> uniq_citations()
      |> Enum.take(@max_cards)

    if selected != [] do
      {presentation_from_citations(mode, selected), nil}
    else
      {none(), "invalid_presentation_keys"}
    end
  end

  defp selected_citations(%RAGContext{} = context, %{selected_products: products})
       when is_list(products) and products != [] do
    products
    |> Enum.map(&citation_by_identity(context, &1))
    |> Enum.filter(&match?(%Citation{}, &1))
    |> uniq_citations()
  end

  defp selected_citations(%RAGContext{} = context, %{selected_citation_keys: keys}) do
    citations_by_key = Map.new(context.citations, &{&1.key, &1})

    keys
    |> Enum.map(&Map.get(citations_by_key, &1))
    |> Enum.filter(&match?(%Citation{}, &1))
  end

  defp public_card_map(%Citation{} = citation) do
    citation
    |> Citation.to_map()
    |> Map.take(@public_card_fields)
  end

  defp internal_map(presentation) do
    %{
      "mode" => presentation.mode,
      "selected_products" => presentation.selected_products,
      "selected_citation_keys" => presentation.selected_citation_keys
    }
  end

  defp normalize_selected_products(products) do
    products
    |> Enum.filter(&is_map/1)
    |> Enum.map(fn product ->
      %{
        "external_id" => string_value(product["external_id"] || product[:external_id]),
        "sku" => string_value(product["sku"] || product[:sku])
      }
      |> Enum.reject(fn {_key, value} -> value == "" end)
      |> Map.new()
    end)
    |> Enum.reject(&(&1 == %{}))
    |> Enum.uniq()
    |> Enum.take(@max_cards)
  end

  defp normalize_citation_keys(keys) do
    keys
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(@max_cards)
  end

  defp citation_by_identity(%RAGContext{} = context, identity) when is_map(identity) do
    external_id = identity["external_id"] || identity[:external_id]
    sku = identity["sku"] || identity[:sku]

    Enum.find(context.citations, fn citation ->
      (is_binary(external_id) and external_id != "" and citation.external_id == external_id) or
        (is_binary(sku) and sku != "" and citation.sku == sku)
    end)
  end

  defp citation_by_identity(_context, _identity), do: nil

  defp citation_by_key(%RAGContext{} = context, key) when is_binary(key) do
    Enum.find(context.citations, &(&1.key == key))
  end

  defp presentation_from_citations(mode, citations) do
    %{
      mode: mode,
      selected_products: Enum.map(citations, &product_identity/1),
      selected_citation_keys: Enum.map(citations, & &1.key)
    }
  end

  defp product_identity(%Citation{} = citation) do
    %{
      "external_id" => citation.external_id,
      "sku" => citation.sku
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp uniq_citations(citations) do
    citations
    |> Enum.reduce({[], MapSet.new()}, fn %Citation{} = citation, {kept, seen} ->
      key = citation.external_id || citation.sku || citation.key

      if MapSet.member?(seen, key) do
        {kept, seen}
      else
        {kept ++ [citation], MapSet.put(seen, key)}
      end
    end)
    |> elem(0)
  end

  defp string_value(value) when is_binary(value), do: String.trim(value)
  defp string_value(_value), do: ""

  defp contract_issue(issues) when is_list(issues) do
    issues
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> case do
      [] -> nil
      issues -> Enum.join(issues, ";")
    end
  end

  defp invalid_contract_error(message, contract_failure) do
    Error.invalid_response(message, %{"contract_failure" => contract_failure})
  end

  defp maybe_put_contract_issue(metadata, nil), do: metadata

  defp maybe_put_contract_issue(metadata, issue),
    do: Map.put(metadata, @contract_issue_metadata_key, issue)
end
