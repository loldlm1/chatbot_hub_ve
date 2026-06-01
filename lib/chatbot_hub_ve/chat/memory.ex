defmodule ChatbotHubVe.Chat.Memory do
  @moduledoc false

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.MemoryPatch
  alias ChatbotHubVe.Chat.PromptXml
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.RAG.Citation
  alias ChatbotHubVe.RAG.Context, as: RAGContext

  @constraint_terms ~w(
    negro negra sucio sucia humedad oxidado oxidada roto rota fuga botando agua madera pared
    cemento bloque lavamanos lavaplatos poceta tuberia aire acondicionado cuadro decoracion
    general profesional domestico
  )
  @broad_goal_terms ~w(casa hogar vivienda construir construccion reparar reparacion remodelar)
  @topic_stopwords ~w(
    a al algo algun alguna algunas algunos con contra de del el ella en entre esa ese eso esta
    este esto la las le lo los me mi mis no nos o para pero por que se si su sus te tu tus un una
    unas uno unos y
  )

  def empty_attrs do
    %{
      active_intent: nil,
      known_constraints: [],
      prior_topics: [],
      durable_facts: [],
      products_discussed: [],
      negative_catalog_findings: [],
      unresolved_questions: [],
      clarification_count: 0,
      metadata: %{}
    }
  end

  def update_attrs(
        %SessionMemory{} = memory,
        %Message{} = user_message,
        %Message{} = assistant_message,
        opts \\ []
      ) do
    grounding_context = Keyword.get(opts, :grounding_context)
    now = Keyword.get(opts, :now, DateTime.utc_now(:second))
    user_text = user_message.content_redacted || ""
    assistant_text = assistant_message.content_redacted || ""
    grounding = assistant_message.metadata["grounding"] || %{}
    presentation = get_in(grounding, ["presentation", "mode"]) || "none"
    selected_cards = Map.get(grounding, "citations", [])

    semantic_attrs =
      opts
      |> Keyword.get(:planner_memory_patch)
      |> MemoryPatch.semantic_attrs(now)

    new_intent =
      Map.get(semantic_attrs, :active_intent) || memory.active_intent || memory.normalized_intent

    previous_intent = memory.active_intent || memory.normalized_intent
    planner_updated_intent? = Map.has_key?(semantic_attrs, :active_intent)
    topic_changed? = planner_updated_intent? and topic_changed?(previous_intent, new_intent)

    unresolved_question =
      Map.get(semantic_attrs, :unresolved_question, memory.unresolved_question)

    selected_products = selected_product_items(grounding_context, selected_cards, now)

    {active_product_context, prior_product_context} =
      product_context_memory(memory, selected_products, topic_changed?)

    %{
      normalized_intent: Map.get(semantic_attrs, :normalized_intent, memory.normalized_intent),
      active_intent: Map.get(semantic_attrs, :active_intent, memory.active_intent),
      known_constraints:
        Map.get(semantic_attrs, :known_constraints, memory.known_constraints || []),
      prior_topics:
        prior_topics(memory.prior_topics, previous_intent, new_intent, topic_changed?, now),
      durable_facts: memory.durable_facts || [],
      products_discussed:
        merge_products(
          memory.products_discussed,
          selected_products
        ),
      negative_catalog_findings:
        merge_negative_findings(
          memory.negative_catalog_findings,
          negative_finding_items(grounding_context, user_text, assistant_text, presentation, now)
        ),
      unresolved_question: unresolved_question,
      unresolved_questions:
        semantic_unresolved_questions(memory, semantic_attrs, new_intent, topic_changed?, now),
      clarification_count: clarification_count(memory, assistant_text, presentation),
      last_recommendation_summary:
        recommendation_summary(assistant_text, presentation, selected_cards) ||
          memory.last_recommendation_summary,
      last_calculated_at: now,
      metadata:
        safe_metadata(memory.metadata, grounding_context, presentation)
        |> merge_semantic_metadata(
          Map.get(semantic_attrs, :metadata),
          Keyword.get(opts, :planner_memory_patch_status)
        )
        |> Map.put("active_product_context", active_product_context)
        |> Map.put("prior_product_context", prior_product_context)
        |> Map.put("product_memory_policy", %{
          "active_scope" => "current_intent",
          "prior_scope" => "planner_related_or_explicit_reference_only"
        })
    }
  end

  def rebuild_attrs(messages, traces, opts \\ []) when is_list(messages) and is_list(traces) do
    now = Keyword.get(opts, :now, DateTime.utc_now(:second))
    latest_user = messages |> Enum.filter(&match?(%{role: "user"}, &1)) |> List.last()
    assistant_messages = Enum.filter(messages, &match?(%{role: "assistant"}, &1))
    latest_assistant = List.last(assistant_messages)

    products =
      assistant_messages
      |> Enum.flat_map(fn message ->
        message.metadata
        |> Kernel.||(%{})
        |> get_in(["grounding", "citations"])
        |> List.wrap()
        |> Enum.map(&product_from_public_card(&1, now))
      end)
      |> Enum.reject(&is_nil/1)

    findings =
      traces
      |> Enum.filter(&(&1.result_count == 0))
      |> Enum.map(fn trace ->
        %{
          "query" => safe_text(trace.query_redacted, 160),
          "reason" => "retrieval_zero_results",
          "at" => DateTime.to_iso8601(trace.inserted_at || now)
        }
      end)

    products = dedupe_items(products, "title")

    %{
      normalized_intent: if(latest_user, do: normalized_intent(latest_user.content_redacted)),
      active_intent: if(latest_user, do: normalized_intent(latest_user.content_redacted)),
      known_constraints:
        if(latest_user, do: constraint_items(latest_user.content_redacted, now), else: []),
      prior_topics: rebuild_prior_topics(messages, now),
      durable_facts: rebuild_durable_facts(messages, now),
      products_discussed: products,
      negative_catalog_findings: dedupe_items(findings, "query"),
      unresolved_question: rebuild_unresolved_question(latest_user, latest_assistant),
      unresolved_questions: rebuild_unresolved_questions(latest_user, latest_assistant, now),
      clarification_count: Enum.count(assistant_messages, &clarification?/1),
      last_recommendation_summary:
        latest_assistant &&
          safe_text(latest_assistant.content_redacted, SessionMemory.max_summary()),
      last_calculated_at: now,
      metadata: %{
        "source" => "repair",
        "trace_count" => length(traces),
        "active_product_context" => Enum.take(products, 3),
        "prior_product_context" => []
      }
    }
  end

  def prompt_text(memory, opts \\ [])
  def prompt_text(nil, _opts), do: nil

  def prompt_text(%SessionMemory{} = memory, opts) do
    character_budget = Keyword.get(opts, :character_budget, 1_600)
    include_prior_topics? = Keyword.get(opts, :include_prior_topics, true)

    payload = memory_prompt_payload(memory, include_prior_topics?)

    if empty_memory_payload?(payload) do
      nil
    else
      payload
      |> fit_memory_payload(character_budget)
      |> memory_prompt_text()
    end
  end

  def estimate_tokens(memory, opts \\ [])

  def estimate_tokens(%SessionMemory{} = memory, opts) do
    memory
    |> prompt_text(opts)
    |> PromptBudget.estimate_tokens()
  end

  def estimate_tokens(_memory, _opts), do: 0

  defp normalized_intent(text) do
    text
    |> safe_text(SessionMemory.max_short_text())
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\s]/u, " ")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, SessionMemory.max_short_text())
  end

  defp constraint_items(text, now) do
    normalized = normalized_intent(text)

    @constraint_terms
    |> Enum.filter(&String.contains?(normalized, &1))
    |> Enum.map(fn term ->
      %{"value" => term, "source" => "user_message", "at" => DateTime.to_iso8601(now)}
    end)
  end

  defp selected_product_items(%RAGContext{} = context, selected_cards, now) do
    selected_titles =
      selected_cards
      |> List.wrap()
      |> Enum.map(&Map.get(&1, "title"))
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    context.citations
    |> Enum.filter(fn citation ->
      MapSet.member?(selected_titles, citation.title) or
        public_card_selected?(selected_cards, citation)
    end)
    |> Enum.map(&product_from_citation(&1, now))
  end

  defp selected_product_items(_context, selected_cards, now) do
    selected_cards
    |> List.wrap()
    |> Enum.map(&product_from_public_card(&1, now))
    |> Enum.reject(&is_nil/1)
  end

  defp public_card_selected?(selected_cards, %Citation{} = citation) do
    Enum.any?(List.wrap(selected_cards), fn card ->
      Map.get(card, "title") == citation.title or Map.get(card, "url") == citation.url
    end)
  end

  defp product_from_citation(%Citation{} = citation, now) do
    %{
      "key" => citation.key,
      "title" => safe_text(citation.title, 120),
      "external_id" => safe_text(citation.external_id, 120),
      "sku" => safe_text(citation.sku, 120),
      "url" => citation.url,
      "last_seen_at" => DateTime.to_iso8601(now)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp product_from_public_card(%{} = card, now) do
    external_id = safe_text(Map.get(card, "external_id"), 120)
    sku = safe_text(Map.get(card, "sku"), 120)
    title = Map.get(card, "title")

    if has_text?(external_id) or has_text?(sku) do
      %{
        "title" => safe_text(title, 120),
        "external_id" => external_id,
        "sku" => sku,
        "url" => safe_text(Map.get(card, "url"), 500),
        "last_seen_at" => DateTime.to_iso8601(now)
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
      |> Map.new()
    end
  end

  defp product_from_public_card(_card, _now), do: nil

  defp negative_finding_items(%RAGContext{citations: []}, user_text, assistant_text, _mode, now) do
    [
      %{
        "query" => normalized_intent(user_text),
        "reason" => negative_reason(assistant_text),
        "at" => DateTime.to_iso8601(now)
      }
    ]
  end

  defp negative_finding_items(_context, user_text, assistant_text, "none", now) do
    if negative_answer?(assistant_text) do
      [
        %{
          "query" => normalized_intent(user_text),
          "reason" => negative_reason(assistant_text),
          "at" => DateTime.to_iso8601(now)
        }
      ]
    else
      []
    end
  end

  defp negative_finding_items(_context, _user_text, _assistant_text, _mode, _now), do: []

  defp unresolved_question(user_text, assistant_text, "none") do
    cond do
      question?(assistant_text) -> safe_text(user_text, SessionMemory.max_short_text())
      negative_answer?(assistant_text) -> safe_text(user_text, SessionMemory.max_short_text())
      true -> nil
    end
  end

  defp unresolved_question(_user_text, assistant_text, _presentation) do
    if question?(assistant_text), do: safe_text(assistant_text, SessionMemory.max_short_text())
  end

  defp rebuild_unresolved_question(nil, _assistant), do: nil
  defp rebuild_unresolved_question(_user, nil), do: nil

  defp rebuild_unresolved_question(user, assistant) do
    unresolved_question(
      user.content_redacted,
      assistant.content_redacted,
      latest_presentation(assistant)
    )
  end

  defp rebuild_unresolved_questions(latest_user, latest_assistant, now) do
    case rebuild_unresolved_question(latest_user, latest_assistant) do
      question when is_binary(question) ->
        [
          %{
            "question" => question,
            "intent" => normalized_intent(question),
            "at" => DateTime.to_iso8601(now)
          }
        ]

      _other ->
        []
    end
  end

  defp clarification_count(%SessionMemory{} = memory, assistant_text, presentation) do
    base = memory.clarification_count || 0

    if presentation == "none" and question?(assistant_text) and
         not negative_answer?(assistant_text) do
      base + 1
    else
      base
    end
  end

  defp recommendation_summary(assistant_text, presentation, selected_cards)
       when presentation in ["recommended", "related"] do
    card_titles =
      selected_cards
      |> List.wrap()
      |> Enum.map(&Map.get(&1, "title"))
      |> Enum.reject(&is_nil/1)
      |> Enum.take(3)
      |> Enum.join(", ")

    [safe_text(assistant_text, 500), card_titles]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" Productos: ")
    |> String.slice(0, SessionMemory.max_summary())
  end

  defp recommendation_summary(_assistant_text, _presentation, _selected_cards), do: nil

  defp merge_prior_topics(existing, incoming), do: merge_items(existing, incoming, "intent")
  defp merge_products(existing, incoming), do: merge_items(existing, incoming, "title")
  defp merge_negative_findings(existing, incoming), do: merge_items(existing, incoming, "query")

  defp prior_topics(existing, previous_intent, new_intent, true, now)
       when is_binary(previous_intent) and previous_intent != "" do
    merge_prior_topics(existing, [
      %{
        "intent" => previous_intent,
        "relation" => topic_relation(previous_intent, new_intent),
        "at" => DateTime.to_iso8601(now)
      }
    ])
  end

  defp prior_topics(existing, _previous_intent, _new_intent, _topic_changed?, _now),
    do: existing || []

  defp durable_fact_items(text, now) do
    normalized = normalized_intent(text)

    if Enum.any?(@broad_goal_terms, &String.contains?(normalized, &1)) do
      [
        %{
          "value" => "proyecto de hogar o vivienda",
          "source" => "user_message",
          "at" => DateTime.to_iso8601(now)
        }
      ]
    else
      []
    end
  end

  defp product_context_memory(%SessionMemory{} = memory, selected_products, topic_changed?) do
    previous_active = memory_product_context(memory, "active_product_context")
    previous_prior = memory_product_context(memory, "prior_product_context")

    cond do
      selected_products != [] ->
        active = Enum.take(selected_products, 3)
        prior = merge_products(previous_prior, previous_active) |> Enum.take(-6)
        {active, prior}

      topic_changed? ->
        {[], merge_products(previous_prior, previous_active) |> Enum.take(-6)}

      true ->
        {previous_active, previous_prior}
    end
  end

  defp memory_product_context(%SessionMemory{metadata: metadata}, key) when is_map(metadata) do
    metadata
    |> Map.get(key, [])
    |> List.wrap()
    |> Enum.filter(&anchored_product?/1)
    |> Enum.take(6)
  end

  defp memory_product_context(_memory, _key), do: []

  defp anchored_product?(%{} = product) do
    has_text?(product["external_id"]) or has_text?(product["sku"])
  end

  defp anchored_product?(_product), do: false

  defp rebuild_prior_topics(messages, now) do
    messages
    |> Enum.filter(&match?(%{role: "user"}, &1))
    |> Enum.map(&normalized_intent(&1.content_redacted))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.reduce({nil, []}, fn intent, {previous, topics} ->
      if topic_changed?(previous, intent) and is_binary(previous) do
        {intent,
         merge_prior_topics(topics, [
           %{
             "intent" => previous,
             "relation" => topic_relation(previous, intent),
             "at" => DateTime.to_iso8601(now)
           }
         ])}
      else
        {intent, topics}
      end
    end)
    |> elem(1)
  end

  defp rebuild_durable_facts(messages, now) do
    messages
    |> Enum.filter(&match?(%{role: "user"}, &1))
    |> Enum.flat_map(&durable_fact_items(&1.content_redacted, now))
    |> dedupe_items("value")
  end

  defp unresolved_questions(_existing, nil, _intent, _topic_changed?, _now), do: []

  defp unresolved_questions(existing, question, intent, topic_changed?, now) do
    base = if topic_changed?, do: [], else: existing || []

    merge_items(
      base,
      [%{"question" => question, "intent" => intent, "at" => DateTime.to_iso8601(now)}],
      "question"
    )
  end

  defp semantic_unresolved_questions(
         memory,
         %{unresolved_questions: [_ | _] = questions},
         intent,
         topic_changed?,
         now
       ) do
    existing = if topic_changed?, do: [], else: memory.unresolved_questions || []

    questions
    |> Enum.reduce(existing, fn %{"question" => question}, acc ->
      unresolved_questions(acc, question, intent, false, now)
    end)
  end

  defp semantic_unresolved_questions(memory, _semantic_attrs, _intent, _topic_changed?, _now),
    do: memory.unresolved_questions || []

  defp topic_changed?(nil, _new_intent), do: false
  defp topic_changed?("", _new_intent), do: false
  defp topic_changed?(_previous_intent, nil), do: false
  defp topic_changed?(_previous_intent, ""), do: false

  defp topic_changed?(previous_intent, new_intent) do
    similarity(previous_intent, new_intent) < 0.2
  end

  defp topic_relation(previous_intent, new_intent) do
    if broad_goal_related?(previous_intent, new_intent), do: "related", else: "shifted"
  end

  defp broad_goal_related?(left, right) do
    Enum.any?(@broad_goal_terms, fn term ->
      String.contains?(left || "", term) or String.contains?(right || "", term)
    end)
  end

  defp similarity(left, right) do
    left_terms = topic_terms(left)
    right_terms = topic_terms(right)
    union = MapSet.union(left_terms, right_terms) |> MapSet.size()

    if union == 0 do
      0.0
    else
      MapSet.intersection(left_terms, right_terms) |> MapSet.size() |> Kernel./(union)
    end
  end

  defp topic_terms(text) do
    text
    |> normalized_intent()
    |> String.split(~r/\s+/u, trim: true)
    |> Enum.reject(&(&1 in @topic_stopwords))
    |> MapSet.new()
  end

  defp merge_items(existing, incoming, key) do
    existing
    |> List.wrap()
    |> Kernel.++(List.wrap(incoming))
    |> dedupe_items(key)
    |> Enum.take(-SessionMemory.max_items())
  end

  defp dedupe_items(items, key) do
    items
    |> Enum.filter(&is_map/1)
    |> Enum.reduce([], fn item, acc ->
      value = item[key]

      if is_binary(value) and Enum.any?(acc, &(&1[key] == value)) do
        acc
      else
        acc ++ [compact_item(item)]
      end
    end)
  end

  defp compact_item(item) do
    item
    |> Enum.map(fn {key, value} -> {to_string(key), safe_value(value)} end)
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp safe_metadata(metadata, grounding_context, presentation) do
    metadata
    |> Kernel.||(%{})
    |> Map.take(["source", "semantic_memory"])
    |> Map.put("source", "planner_guided_backend_evidence")
    |> Map.put("last_presentation_mode", presentation)
    |> maybe_put("last_retrieval_mode", retrieval_mode(grounding_context))
  end

  defp merge_semantic_metadata(metadata, nil, status),
    do: maybe_put(metadata, "planner_memory_patch_status", status)

  defp merge_semantic_metadata(metadata, semantic_metadata, status)
       when is_map(semantic_metadata) do
    metadata
    |> Map.put("semantic_memory", semantic_metadata)
    |> maybe_put("planner_memory_patch_status", status)
  end

  defp retrieval_mode(%RAGContext{} = context), do: context.retrieval_mode
  defp retrieval_mode(_context), do: nil

  defp latest_presentation(%Message{metadata: metadata}) when is_map(metadata) do
    get_in(metadata, ["grounding", "presentation", "mode"]) || "none"
  end

  defp latest_presentation(_message), do: "none"

  defp clarification?(%Message{content_redacted: content, metadata: metadata}) do
    latest_presentation(%Message{content_redacted: content, metadata: metadata}) == "none" and
      question?(content || "") and not negative_answer?(content || "")
  end

  defp question?(text), do: is_binary(text) and String.contains?(text, "?")

  defp negative_answer?(text) when is_binary(text) do
    normalized = String.downcase(text)

    String.contains?(normalized, [
      "no tenemos",
      "no dispon",
      "no contamos",
      "no encontre",
      "no encontr",
      "no hay",
      "no pude encontrar"
    ])
  end

  defp negative_answer?(_text), do: false

  defp negative_reason(text) do
    if negative_answer?(text), do: "assistant_no_suitable_product", else: "no_retrieved_products"
  end

  defp memory_prompt_payload(%SessionMemory{} = memory, include_prior_topics?) do
    semantic_memory =
      %{
        "active_intent" => memory.active_intent || memory.normalized_intent,
        "known_constraints" => item_values(memory.known_constraints, "value", 6),
        "unresolved_questions" => item_values(memory.unresolved_questions, "question", 6)
      }
      |> Map.merge(semantic_metadata_prompt(memory))
      |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
      |> Map.new()

    evidence_memory =
      %{
        "clarification_count" => memory.clarification_count || 0,
        "durable_facts" => item_values(memory.durable_facts, "value", 6),
        "prior_topics" =>
          if(include_prior_topics?, do: item_values(memory.prior_topics, "intent", 6), else: []),
        "active_products" =>
          product_identities(memory_product_context(memory, "active_product_context")),
        "prior_products" =>
          product_identities(memory_product_context(memory, "prior_product_context")),
        "products_discussed" => item_values(memory.products_discussed, "title", 6),
        "negative_catalog_findings" => item_values(memory.negative_catalog_findings, "query", 6),
        "last_recommendation_summary" => memory.last_recommendation_summary
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
      |> Map.new()

    %{
      "semantic_memory" => semantic_memory,
      "evidence_memory" => evidence_memory
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] or value == %{} end)
    |> Map.new()
  end

  defp semantic_metadata_prompt(%SessionMemory{metadata: metadata}) when is_map(metadata) do
    metadata
    |> Map.get("semantic_memory", %{})
    |> case do
      %{} = semantic_memory ->
        Map.take(semantic_memory, [
          "preference_hints",
          "followup_reference",
          "conversation_goal",
          "language_or_tone_hint"
        ])

      _other ->
        %{}
    end
  end

  defp semantic_metadata_prompt(_memory), do: %{}

  defp empty_memory_payload?(payload) when is_map(payload), do: map_size(payload) == 0

  defp memory_prompt_text(payload) do
    """
    #{PromptXml.render("memoria_de_la_conversacion", payload, item_tags: %{"active_products" => "product", "durable_facts" => "fact", "known_constraints" => "constraint", "negative_catalog_findings" => "finding", "prior_products" => "product", "prior_topics" => "topic", "products_discussed" => "product", "unresolved_questions" => "question"})}
    #{PromptXml.rules("politica_del_uso_de_memoria", ["Usa este estado para mantener continuidad.", "Distingue la intencion activa de temas previos cuando esten presentes.", "Reutiliza productos activos solo si el turno actual sigue relacionado.", "Reutiliza productos previos solo si el cliente los referencia explicitamente o el planificador marca relacion.", "Evita preguntas repetidas si no hay informacion nueva.", "No muestres esta memoria interna al cliente."])}
    """
    |> String.trim()
  end

  defp fit_memory_payload(payload, character_budget)
       when is_integer(character_budget) and character_budget > 0 do
    payload = truncate_memory_payload(payload, 220)

    if String.length(memory_prompt_text(payload)) <= character_budget do
      payload
    else
      payload
      |> Map.drop([
        "prior_topics",
        "prior_products",
        "products_discussed",
        "last_recommendation_summary"
      ])
      |> truncate_memory_payload(140)
    end
  end

  defp fit_memory_payload(payload, _character_budget), do: payload

  defp truncate_memory_payload(payload, max_length) do
    Map.new(payload, fn {key, value} -> {key, truncate_memory_value(value, max_length)} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  defp truncate_memory_value(value, max_length) when is_binary(value) do
    safe_text(value, max_length)
  end

  defp truncate_memory_value(values, max_length) when is_list(values) do
    Enum.map(values, &truncate_memory_value(&1, max_length))
  end

  defp truncate_memory_value(%{} = value, max_length) do
    Map.new(value, fn {key, item} -> {key, truncate_memory_value(item, max_length)} end)
    |> Enum.reject(fn {_key, item} -> item in [nil, "", []] end)
    |> Map.new()
  end

  defp truncate_memory_value(value, _max_length), do: value

  defp item_values(items, field, limit) do
    items
    |> List.wrap()
    |> Enum.map(&Map.get(&1, field))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.take(limit)
  end

  defp product_identities(products) do
    products
    |> List.wrap()
    |> Enum.map(&product_identity/1)
    |> Enum.reject(&(&1 == %{}))
    |> Enum.take(4)
  end

  defp product_identity(%{} = product) do
    %{
      "title" => product["title"],
      "external_id" => product["external_id"],
      "sku" => product["sku"]
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp product_identity(_product), do: %{}

  defp safe_text(value, max_length) when is_binary(value) do
    value
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, max_length)
  end

  defp safe_text(_value, _max_length), do: nil

  defp has_text?(value) when is_binary(value), do: String.trim(value) != ""
  defp has_text?(_value), do: false

  defp safe_value(value) when is_binary(value), do: safe_text(value, 500)
  defp safe_value(value) when is_boolean(value) or is_integer(value) or is_nil(value), do: value
  defp safe_value(value), do: value |> inspect() |> String.slice(0, 500)

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
