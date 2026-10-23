defmodule AgenticAssistantPlatformVe.Chat.RecommendationPresentation do
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Chat.AnswerClaims
  alias AgenticAssistantPlatformVe.Chat.MoneyAmount
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.RAG.Citation
  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext
  alias AgenticAssistantPlatformVe.RAG.ProductResult

  @modes ~w(none related recommended)
  @max_cards 5
  @contract_metadata_key "recommendation_presentation"
  @contract_issue_metadata_key "recommendation_presentation_issue"
  @public_card_fields ~w(
    title
    store_name
    source_label
    source_store_id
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
                "Respuesta visible al cliente en espanol. No puede estar vacia; si falta evidencia suficiente, explica la limitacion y pide el dato minimo util. No uses HTML, tablas, enlaces, encabezados Markdown, claves de cita, external_id, SKU, IDs internos, carrito, compra, reserva ni pedidos."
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
                  "external_id" => %{
                    "type" => ["string", "null"],
                    "description" =>
                      "Identificador externo exacto de un producto presente en catalog_evidence."
                  },
                  "sku" => %{
                    "type" => ["string", "null"],
                    "description" =>
                      "SKU exacto de un producto presente en catalog_evidence cuando este disponible."
                  }
                },
                "required" => ["external_id", "sku"]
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

  def normalize_response(response, context, opts \\ [])

  def normalize_response(%Response{tool_calls: [_ | _]} = response, _context, _opts),
    do: {:ok, response, none()}

  def normalize_response(%Response{} = response, context, opts) do
    with {:ok, answer_text, requested_presentation} <- answer_parts(response),
         {:ok, presentation, presentation_issue} <-
           validate_presentation(requested_presentation, context),
         {:ok, answer_text, presentation, presentation_issue} <-
           grounded_answer(answer_text, presentation, presentation_issue, context, opts) do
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

  def validate_planner_fast_path(answer_text, source) when is_binary(answer_text) do
    with {:ok, answer_text} <- normalize_answer_text(answer_text),
         :ok <- validate_planner_fast_path_claims(answer_text, source) do
      :ok
    end
  end

  def validate_planner_fast_path(_answer_text, _source),
    do:
      {:error,
       invalid_contract_error("Planner fast-path answer is invalid", "invalid_fast_path_answer")}

  def recoverable_planner_fast_path_boundary?(%Error{metadata: metadata}) when is_map(metadata) do
    metadata["planner_fast_path"] == true and metadata["capability_gap_recoverable"] == true
  end

  def recoverable_planner_fast_path_boundary?(_error), do: false

  def planner_fast_path_capability_gap_category(%Error{metadata: metadata})
      when is_map(metadata) do
    case metadata["capability_gap_category"] do
      category
      when category in ["mutable_commerce", "read_only_volatile_facts", "security_boundary"] ->
        category

      _other ->
        "other"
    end
  end

  def planner_fast_path_capability_gap_category(_error), do: "other"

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

  defp answer_from_content(%Response{provider: "openrouter", content: content}) do
    with {:ok, %{} = envelope} <- decode_envelope(content),
         :ok <- validate_required_contract_fields(envelope),
         {:ok, answer_text} <- normalize_answer_text(envelope["answer_text"]) do
      {:ok, answer_text, requested_presentation(envelope)}
    end
  end

  defp answer_from_content(%Response{content: content}) do
    case decode_envelope(content) do
      {:ok, %{} = envelope} ->
        with :ok <- validate_required_contract_fields(envelope),
             {:ok, answer_text} <- normalize_answer_text(envelope["answer_text"]) do
          {:ok, answer_text, requested_presentation(envelope)}
        end

      {:error, _error} ->
        with {:ok, answer_text} <- normalize_answer_text(content) do
          {:ok, answer_text, none()}
        end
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
       do: {:ok, none(), nil}

  defp validate_presentation(%{mode: "none"}, _context),
    do: {:ok, none(), "invalid_presentation_keys"}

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
        {:error,
         invalid_contract_error(
           "Assistant answer did not select valid catalog products",
           "invalid_selected_products"
         )}
    end
  end

  defp validate_presentation(_presentation, _context),
    do:
      {:error,
       invalid_contract_error(
         "Assistant answer presentation contract is invalid",
         "invalid_presentation_contract"
       )}

  defp validate_selected_products(mode, products, %RAGContext{} = context) do
    requested = normalize_selected_products(products)

    selected =
      requested
      |> Enum.map(&citation_by_identity(context, &1))
      |> Enum.filter(&match?(%Citation{}, &1))
      |> uniq_citations()
      |> Enum.take(@max_cards)

    if selected != [] do
      issue =
        if length(selected) < length(requested) do
          "invalid_presentation_products"
        end

      {:ok, presentation_from_citations(mode, selected), issue}
    else
      {:error,
       invalid_contract_error(
         "Assistant answer selected products are not valid tenant catalog products",
         "invalid_selected_products"
       )}
    end
  end

  defp grounded_answer(answer_text, presentation, presentation_issue, context, opts) do
    claim_report = AnswerClaims.extract(answer_text)

    unsupported_claims =
      unsupported_claims(claim_report, presentation, context, answer_text, opts)

    if unsupported_claims == [] do
      {:ok, answer_text, presentation, presentation_issue}
    else
      {:error,
       invalid_contract_error(
         "Assistant answer includes unsupported grounded claims",
         "unsupported_grounding_claims",
         grounding_failure_metadata(claim_report, unsupported_claims, context)
       )}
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
      {:ok, presentation_from_citations(mode, selected), nil}
    else
      {:error,
       invalid_contract_error(
         "Assistant answer selected products are not valid tenant catalog products",
         "invalid_selected_products"
       )}
    end
  end

  defp selected_citations(%RAGContext{} = context, %{selected_citation_keys: keys})
       when is_list(keys) and keys != [] do
    citations_by_key = Map.new(context.citations, &{&1.key, &1})
    keys |> Enum.map(&Map.get(citations_by_key, &1)) |> Enum.filter(&match?(%Citation{}, &1))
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

  defp unsupported_claims(%{"claims" => claims}, presentation, context, answer_text, opts)
       when is_list(claims) do
    claims
    |> Enum.reject(
      &(claim_supported?(&1, presentation, context) or
          capability_gap_limitation_claim_allowed?(&1, answer_text, opts))
    )
    |> Enum.map(&safe_unsupported_claim/1)
  end

  defp unsupported_claims(_claim_report, _presentation, _context, _answer_text, _opts), do: []

  defp validate_planner_fast_path_claims(answer_text, source) do
    claim_report = AnswerClaims.extract(answer_text)

    unsupported_claims =
      claim_report
      |> Map.get("claims", [])
      |> Enum.reject(&planner_fast_path_claim_allowed?/1)
      |> Enum.map(&safe_unsupported_claim/1)

    if unsupported_claims == [] do
      :ok
    else
      {:error,
       invalid_contract_error(
         "Planner fast-path answer includes unsupported grounded claims",
         "unsupported_grounding_claims",
         planner_fast_path_grounding_metadata(claim_report, unsupported_claims, source)
       )}
    end
  end

  defp planner_fast_path_claim_allowed?(%{"polarity" => "limitation"}), do: true
  defp planner_fast_path_claim_allowed?(_claim), do: false

  defp claim_supported?(%{"polarity" => "limitation"}, _presentation, _context), do: true

  defp claim_supported?(%{"category" => "price"} = claim, presentation, context) do
    selected = selected_citations_for_grounding(context, presentation)
    price_facts = selected |> Enum.flat_map(&citation_price_facts/1)

    cond do
      selected == [] ->
        false

      claim["values"] in [nil, []] ->
        price_facts != []

      true ->
        Enum.all?(claim["values"], &price_value_supported?(&1, price_facts))
    end
  end

  defp claim_supported?(%{"category" => category, "polarity" => polarity}, presentation, context)
       when category in ["stock", "availability"] do
    selected = selected_citations_for_grounding(context, presentation)

    Enum.any?(selected, fn citation ->
      supports_boolean_claim?(citation, [:in_stock, :available], polarity)
    end)
  end

  defp claim_supported?(
         %{"category" => "purchasability", "polarity" => polarity},
         presentation,
         context
       ) do
    selected = selected_citations_for_grounding(context, presentation)

    Enum.any?(selected, fn citation ->
      supports_boolean_claim?(citation, [:purchasable], polarity)
    end)
  end

  defp claim_supported?(%{"category" => category}, _presentation, _context)
       when category in ["delivery", "returns", "warranty", "payment_method", "store_policy"],
       do: false

  defp claim_supported?(_claim, _presentation, _context), do: true

  defp capability_gap_limitation_claim_allowed?(%{"category" => category}, answer_text, opts)
       when category in ["price", "purchasability", "payment_method", "store_policy"] do
    capability_gap_context?(opts) and AnswerClaims.capability_limitation_text?(answer_text)
  end

  defp capability_gap_limitation_claim_allowed?(_claim, _answer_text, _opts), do: false

  defp capability_gap_context?(opts) when is_list(opts) do
    opts
    |> Keyword.get(:planner_state, %{})
    |> planner_state_decision()
    |> capability_gap_decision?()
  end

  defp capability_gap_context?(_opts), do: false

  defp planner_state_decision(%{decision: decision}) when is_map(decision), do: decision
  defp planner_state_decision(%{"decision" => decision}) when is_map(decision), do: decision
  defp planner_state_decision(decision) when is_map(decision), do: decision
  defp planner_state_decision(_planner_state), do: %{}

  defp capability_gap_decision?(decision) when is_map(decision) do
    action = Map.get(decision, :turn_action, Map.get(decision, "turn_action"))

    category =
      Map.get(
        decision,
        :capability_gap_category,
        Map.get(decision, "capability_gap_category")
      )

    action == "capability_gap" and
      category in ["mutable_commerce", "read_only_volatile_facts", "security_boundary", "other"]
  end

  defp selected_citations_for_grounding(%RAGContext{} = context, presentation) do
    selected_citations(context, presentation)
  end

  defp selected_citations_for_grounding(_context, _presentation), do: []

  defp supports_boolean_claim?(%Citation{} = citation, fields, "negative") do
    Enum.any?(fields, &(Map.get(citation, &1) == false))
  end

  defp supports_boolean_claim?(%Citation{} = citation, fields, _polarity) do
    Enum.any?(fields, &(Map.get(citation, &1) == true))
  end

  defp citation_price_facts(%Citation{} = citation) do
    []
    |> maybe_add_price_fact(citation.currency, citation.price)
    |> maybe_add_price_text(citation.price_ves)
    |> maybe_add_price_text(citation.price_usd)
    |> maybe_add_price_fact(citation.reference_currency, citation.reference_price)
    |> Enum.uniq()
  end

  defp maybe_add_price_fact(facts, currency, price)
       when is_binary(currency) and is_binary(price) and price != "" do
    amount =
      price
      |> String.split(~r/\s+-\s+/, parts: 2)
      |> hd()
      |> normalize_amount()

    if amount do
      [%{"currency" => normalize_currency(currency), "amount" => amount} | facts]
    else
      facts
    end
  end

  defp maybe_add_price_fact(facts, _currency, _price), do: facts

  defp maybe_add_price_text(facts, text) when is_binary(text) do
    case Regex.run(~r/\b(USD|VES)\s+([0-9]+(?:[.,][0-9]{1,2})?)\b/i, text,
           capture: :all_but_first
         ) do
      [currency, amount] ->
        [
          %{"currency" => normalize_currency(currency), "amount" => normalize_amount(amount)}
          | facts
        ]
        |> Enum.reject(&is_nil(&1["amount"]))

      _other ->
        facts
    end
  end

  defp maybe_add_price_text(facts, _text), do: facts

  defp price_value_supported?(%{"amount" => amount, "currency" => nil}, price_facts)
       when is_binary(amount) do
    Enum.any?(price_facts, &(&1["amount"] == amount))
  end

  defp price_value_supported?(%{"amount" => amount, "currency" => currency}, price_facts)
       when is_binary(amount) and is_binary(currency) do
    Enum.any?(price_facts, &(&1["amount"] == amount and &1["currency"] == currency))
  end

  defp price_value_supported?(_value, _price_facts), do: false

  defp safe_unsupported_claim(claim) do
    %{
      "category" => claim["category"],
      "claim_kind" => claim["claim_kind"],
      "polarity" => claim["polarity"],
      "values" => safe_claim_values(claim["values"]),
      "value_count" => claim["value_count"] || length(List.wrap(claim["values"]))
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp safe_claim_values(values) when is_list(values) do
    values
    |> Enum.map(fn value ->
      value
      |> Map.take(["kind", "currency", "amount"])
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> Map.new()
    end)
    |> Enum.reject(&(&1 == %{}))
    |> Enum.take(10)
  end

  defp safe_claim_values(_values), do: []

  defp grounding_failure_metadata(claim_report, unsupported_claims, context) do
    categories =
      unsupported_claims
      |> Enum.map(& &1["category"])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    claim_kinds = unsupported_claim_kinds(unsupported_claims)

    AnswerClaims.safe_metadata(claim_report)
    |> Map.merge(%{
      "contract_failure" => "unsupported_grounding_claims",
      "grounding_validation" => AnswerClaims.version(),
      "unsupported_claim_count" => length(unsupported_claims),
      "unsupported_claim_categories" => categories,
      "unsupported_claim_kinds" => claim_kinds,
      "unsupported_claims" => unsupported_claims,
      "evidence_status" => evidence_status(context),
      "live_facts_status" => live_facts_status(context),
      "repair_instruction" => "remove_or_qualify_unsupported_visible_claims"
    })
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp planner_fast_path_grounding_metadata(claim_report, unsupported_claims, source) do
    categories =
      unsupported_claims
      |> Enum.map(& &1["category"])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    claim_kinds = unsupported_claim_kinds(unsupported_claims)
    recoverable? = recoverable_planner_fast_path_claims?(unsupported_claims)

    AnswerClaims.safe_metadata(claim_report)
    |> Map.merge(%{
      "grounding_validation" => AnswerClaims.version(),
      "planner_fast_path" => true,
      "answer_source" => safe_answer_source(source),
      "unsupported_claim_count" => length(unsupported_claims),
      "unsupported_claim_categories" => categories,
      "unsupported_claim_kinds" => claim_kinds,
      "capability_gap_recoverable" => recoverable?,
      "capability_gap_category" => capability_gap_category(categories),
      "capability_gap_recovery_reason" => capability_gap_recovery_reason(recoverable?),
      "evidence_status" => "planner_fast_path_no_grounding_context",
      "repair_instruction" =>
        "remove_or_qualify_unsupported_visible_claims_or_choose_evidence_path"
    })
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp unsupported_claim_kinds(unsupported_claims) do
    unsupported_claims
    |> Enum.map(& &1["claim_kind"])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp recoverable_planner_fast_path_claims?(unsupported_claims) do
    Enum.any?(unsupported_claims, fn claim ->
      claim["category"] in ["purchasability", "store_policy"]
    end)
  end

  defp capability_gap_category(categories) do
    cond do
      "purchasability" in categories -> "mutable_commerce"
      "store_policy" in categories -> "read_only_volatile_facts"
      true -> "other"
    end
  end

  defp capability_gap_recovery_reason(true), do: "planner_fast_path_current_runtime_boundary"
  defp capability_gap_recovery_reason(false), do: nil

  defp safe_answer_source(source) do
    source
    |> to_string()
    |> String.replace(~r/[^a-z0-9_:-]+/i, "_")
    |> String.trim("_")
    |> String.slice(0, 80)
  end

  defp evidence_status(%RAGContext{metadata: metadata}) when is_map(metadata) do
    metadata["evidence_status"] || metadata[:evidence_status]
  end

  defp evidence_status(_context), do: nil

  defp live_facts_status(%RAGContext{live_facts_status: status}), do: status
  defp live_facts_status(_context), do: nil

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
    end) || catalog_citation_by_identity(context, external_id, sku)
  end

  defp citation_by_identity(_context, _identity), do: nil

  defp catalog_citation_by_identity(%RAGContext{query: %{tenant_scope: scope}}, external_id, sku) do
    scope
    |> Catalog.list_products(catalog_status: "active")
    |> Enum.find(fn product ->
      (is_binary(external_id) and external_id != "" and product.external_id == external_id) or
        (is_binary(sku) and sku != "" and product.sku == sku)
    end)
    |> case do
      nil ->
        nil

      product ->
        product
        |> ProductResult.new(1.0, "catalog_validation")
        |> ProductResult.with_citation_key(catalog_validation_key(product))
        |> Citation.from_result()
    end
  end

  defp catalog_citation_by_identity(_context, _external_id, _sku), do: nil

  defp catalog_validation_key(product) do
    ["catalog", product.external_id || product.sku || product.id]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(":")
  end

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
      key = citation.key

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

  defp normalize_currency(currency) when is_binary(currency) do
    case String.upcase(currency) do
      "USD" -> "USD"
      "VES" -> "VES"
      _other -> nil
    end
  end

  defp normalize_currency(_currency), do: nil

  defp normalize_amount(amount), do: MoneyAmount.normalize(amount)

  defp invalid_contract_error(message, contract_failure, metadata \\ %{}) do
    metadata =
      metadata
      |> Map.new()
      |> Map.put("contract_failure", contract_failure)

    Error.invalid_response(message, metadata)
  end

  defp maybe_put_contract_issue(metadata, nil), do: metadata

  defp maybe_put_contract_issue(metadata, issue),
    do: Map.put(metadata, @contract_issue_metadata_key, issue)
end
