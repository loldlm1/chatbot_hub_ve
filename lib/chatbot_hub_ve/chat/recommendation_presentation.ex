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
                "Respuesta visible al cliente en espanol. Puede usar listas cortas con '-' o pasos '1.' cuando ayuden. No uses HTML, tablas, enlaces, encabezados Markdown, claves de cita, external_id, SKU ni IDs internos."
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
         :ok <- reject_incomplete_action_language(answer_text) do
      {presentation, presentation_issue} = validate_presentation(requested_presentation, context)

      {answer_text, unsupported_claim_issue} =
        guard_unsupported_product_claim(answer_text, presentation)

      {answer_text, read_only_issue} = guard_read_only_cart_language(answer_text)
      {answer_text, identifier_issue} = guard_internal_identifier_language(answer_text)

      metadata =
        (response.metadata || %{})
        |> Map.put(@contract_metadata_key, internal_map(presentation))
        |> maybe_put_contract_issue(
          contract_issue([
            presentation_issue,
            unsupported_claim_issue,
            read_only_issue,
            identifier_issue
          ])
        )

      {:ok,
       %{
         response
         | content: answer_text,
           metadata: metadata
       }, presentation}
    end
  end

  def validate_planner_fast_path(answer_text, source) when is_binary(answer_text) do
    with {:ok, answer_text} <- normalize_answer_text(answer_text),
         :ok <- reject_incomplete_action_language(answer_text),
         :ok <- reject_fast_path_catalog_claim(answer_text, source) do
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
        {:ok, complete_dangling_opener(answer_text)}
    end
  end

  defp normalize_answer_text(_content),
    do:
      {:error, invalid_contract_error("Assistant answer text is invalid", "invalid_answer_text")}

  defp reject_incomplete_action_language(answer_text) when is_binary(answer_text) do
    normalized = normalize_claim_text(answer_text)

    if Enum.any?(incomplete_action_patterns(), &Regex.match?(&1, normalized)) do
      {:error,
       invalid_contract_error(
         "Assistant answer includes incomplete action language",
         "incomplete_tool_intent_visible"
       )}
    else
      :ok
    end
  end

  defp reject_incomplete_action_language(_answer_text), do: :ok

  defp incomplete_action_patterns do
    [
      ~r/\b(?:voy a|procedo a|permiteme|dame un momento|un momento|espera).{0,100}\b(?:buscar|revisar|consultar|verificar|confirmar)\b/u,
      ~r/\b(?:estoy|sigo).{0,40}\b(?:buscando|revisando|consultando|verificando)\b/u,
      ~r/\b(?:te aviso|te confirmo|ya te digo|ahora te digo)\b/u,
      ~r/\b(?:ya|listo).{0,80}\b(?:agregue|reserve|compre|pedi|solicite)\b/u
    ]
  end

  defp reject_fast_path_catalog_claim(answer_text, source) do
    normalized = normalize_claim_text(answer_text)

    cond do
      cart_mutation_claim?(answer_text) ->
        {:error,
         invalid_contract_error(
           "Planner fast-path answer exceeded contract",
           "fast_path_cart_language"
         )}

      unsupported_product_claim?(answer_text) ->
        {:error,
         invalid_contract_error(
           "Planner fast-path answer exceeded contract",
           "fast_path_product_claim"
         )}

      source == "planner_simple_answer" and
          Regex.match?(
            ~r/\b(?:precio|precios|stock|disponible|cuesta|catalogo|producto|opcion|alternativa|recomiendo|tenemos)\b/u,
            normalized
          ) ->
        {:error,
         invalid_contract_error(
           "Planner fast-path answer exceeded contract",
           "fast_path_catalog_claim"
         )}

      true ->
        :ok
    end
  end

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

  defp complete_dangling_opener(answer_text) do
    answer_text = String.trim(answer_text)

    if dangling_opener?(answer_text) do
      answer_text
      |> String.trim_trailing(":")
      |> Kernel.<>(
        ". Puedo seguir con opciones concretas si me indicas que herramienta o tarea quieres priorizar."
      )
    else
      answer_text
    end
  end

  defp dangling_opener?(answer_text) do
    String.ends_with?(answer_text, ":") and
      not Regex.match?(~r/\n\s*(?:[-*]\s+|\d+[.)]\s+)\S/u, answer_text)
  end

  defp guard_unsupported_product_claim(answer_text, %{mode: "none"}) do
    if unsupported_product_claim?(answer_text) do
      {
        "No encontre un producto adecuado en el catalogo conectado para esa solicitud. Puedo seguir buscando si me das otro nombre, material o uso especifico, o ayudarte con alternativas relacionadas disponibles.",
        "unsupported_product_claim_without_citations"
      }
    else
      {answer_text, nil}
    end
  end

  defp guard_unsupported_product_claim(answer_text, _presentation), do: {answer_text, nil}

  defp unsupported_product_claim?(answer_text) when is_binary(answer_text) do
    answer_text
    |> normalize_claim_text()
    |> claim_sentences()
    |> Enum.any?(&positive_product_claim_sentence?/1)
  end

  defp unsupported_product_claim?(_answer_text), do: false

  defp normalize_claim_text(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
    |> String.downcase()
  end

  defp claim_sentences(text) do
    text
    |> String.split(~r/(?:[.!?]\s+|\n+)/u, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp positive_product_claim_sentence?(sentence) do
    not negative_product_sentence?(sentence) and
      Enum.any?(positive_product_claim_patterns(), &Regex.match?(&1, sentence))
  end

  defp negative_product_sentence?(sentence) do
    Regex.match?(
      ~r/^(?:no|en nuestro catalogo no|actualmente no|por ahora no|no dispongo|no disponemos|no encontre|no he encontrado)\b/u,
      sentence
    )
  end

  defp positive_product_claim_patterns do
    [
      ~r/\bhe encontrado (?:un|una) (?:producto|articulo|opcion|alternativa)\b/u,
      ~r/\bencontre (?:un|una) (?:producto|articulo|opcion|alternativa)\b/u,
      ~r/\btenemos (?:varios?|un|una|estos?|estas?) (?:productos?|articulos?|opciones?|materiales?|herramientas?)\b/u,
      ~r/\b(?:este|esta|ese|esa) (?:producto|articulo|opcion|material|herramienta).{0,120}\b(?:disponible|stock|compra|carrito|pedido)\b/u,
      ~r/\bproducto ideal\b/u,
      ~r/\bproducto que puede servir\b/u,
      ~r/\b(?:agregar|agregarlo|agregarla|incluido|incluyelo|incluyela|incluya|anadir|anadelo|anadela).{0,80}\b(?:compra|carrito|pedido|producto|articulo)\b/u,
      ~r/\b(?:deseas|quieres|te gustaria).{0,120}\b(?:agregar|incluir|anadir).{0,80}\b(?:compra|carrito|pedido|producto|articulo)\b/u
    ]
  end

  defp guard_read_only_cart_language(answer_text) do
    if cart_mutation_claim?(answer_text) do
      sanitized =
        answer_text
        |> remove_cart_mutation_sentences()
        |> String.trim()
        |> case do
          "" -> "Puedes abrir la tarjeta del producto para verlo con detalle."
          text -> text
        end

      {sanitized, "read_only_cart_language_removed"}
    else
      {answer_text, nil}
    end
  end

  defp guard_internal_identifier_language(answer_text) when is_binary(answer_text) do
    sanitized =
      answer_text
      |> strip_inline_internal_identifier_fragments()
      |> strip_internal_identifier_lines()
      |> String.trim()

    cond do
      sanitized == "" ->
        {
          "Puedo ayudarte con productos, precios, disponibilidad y diferencias utiles sin mostrar codigos internos.",
          "customer_identifier_language_removed"
        }

      sanitized != String.trim(answer_text) ->
        {sanitized, "customer_identifier_language_removed"}

      true ->
        {answer_text, nil}
    end
  end

  defp guard_internal_identifier_language(answer_text), do: {answer_text, nil}

  defp strip_internal_identifier_lines(answer_text) do
    answer_text
    |> String.split("\n")
    |> Enum.reject(fn line ->
      Regex.match?(
        ~r/\b(?:external[_ -]?id|trace[_ -]?id|citation[_ -]?key|clave de cita)\b/i,
        line
      ) or Regex.match?(~r/^\s*(?:sku|id)\s*[:=#-]\s*\S+/i, line)
    end)
    |> Enum.join("\n")
  end

  defp strip_inline_internal_identifier_fragments(answer_text) do
    answer_text
    |> String.replace(
      ~r/\s*\((?:external[_ -]?id|trace[_ -]?id|citation[_ -]?key|sku|id)\s*[:=#-]\s*[^)]*\)/i,
      ""
    )
    |> String.replace(~r/\s*\[(?:P\d+|citation[_ -]?key\s*[:=#-]\s*[^\]]+)\]/i, "")
    |> String.replace(
      ~r/\b(?:external[_ -]?id|trace[_ -]?id|citation[_ -]?key)\s*[:=#-]\s*\S+/i,
      ""
    )
    |> String.replace(~r/\bsku\s*[:=#-]\s*\S+/i, "")
  end

  defp cart_mutation_claim?(answer_text) when is_binary(answer_text) do
    answer_text
    |> normalize_claim_text()
    |> then(fn text ->
      Enum.any?(cart_mutation_patterns(), &Regex.match?(&1, text))
    end)
  end

  defp cart_mutation_claim?(_answer_text), do: false

  defp remove_cart_mutation_sentences(answer_text) do
    answer_text
    |> String.split(~r/(?<=[.!?])\s+/u, trim: true)
    |> Enum.reject(fn sentence ->
      sentence
      |> normalize_claim_text()
      |> then(fn normalized ->
        Enum.any?(cart_mutation_patterns(), &Regex.match?(&1, normalized))
      end)
    end)
    |> Enum.join(" ")
  end

  defp cart_mutation_patterns do
    [
      ~r/\b(?:agregar|agregarlo|agregarla|agregado|agregada|incluido|incluida|incluyelo|incluyela|incluya|incluir|anadir|anadelo|anadela|reservar|reservado|comprar|comprarlo|comprarla).{0,100}\b(?:compra|carrito|pedido|producto|articulo)\b/u,
      ~r/\b(?:deseas|quieres|te gustaria).{0,120}\b(?:agregar|incluir|anadir|reservar|comprar).{0,80}\b(?:compra|carrito|pedido|producto|articulo)\b/u
    ]
  end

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
