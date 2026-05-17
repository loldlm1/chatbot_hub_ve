defmodule ChatbotHubVe.Chat.Memory do
  @moduledoc false

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.RAG.Citation
  alias ChatbotHubVe.RAG.Context, as: RAGContext

  @constraint_terms ~w(
    negro negra sucio sucia humedad oxidado oxidada roto rota fuga botando agua madera pared
    cemento bloque lavamanos lavaplatos poceta tuberia aire acondicionado cuadro decoracion
    general profesional domestico
  )

  def empty_attrs do
    %{
      known_constraints: [],
      products_discussed: [],
      negative_catalog_findings: [],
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

    %{
      normalized_intent: normalized_intent(user_text),
      known_constraints:
        merge_constraints(memory.known_constraints, constraint_items(user_text, now)),
      products_discussed:
        merge_products(
          memory.products_discussed,
          selected_product_items(grounding_context, selected_cards, now)
        ),
      negative_catalog_findings:
        merge_negative_findings(
          memory.negative_catalog_findings,
          negative_finding_items(grounding_context, user_text, assistant_text, presentation, now)
        ),
      unresolved_question: unresolved_question(user_text, assistant_text, presentation),
      clarification_count: clarification_count(memory, assistant_text, presentation),
      last_recommendation_summary:
        recommendation_summary(assistant_text, presentation, selected_cards) ||
          memory.last_recommendation_summary,
      last_calculated_at: now,
      metadata: safe_metadata(memory.metadata, grounding_context, presentation)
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

    %{
      normalized_intent: if(latest_user, do: normalized_intent(latest_user.content_redacted)),
      known_constraints:
        if(latest_user, do: constraint_items(latest_user.content_redacted, now), else: []),
      products_discussed: dedupe_items(products, "title"),
      negative_catalog_findings: dedupe_items(findings, "query"),
      unresolved_question: rebuild_unresolved_question(latest_user, latest_assistant),
      clarification_count: Enum.count(assistant_messages, &clarification?/1),
      last_recommendation_summary:
        latest_assistant &&
          safe_text(latest_assistant.content_redacted, SessionMemory.max_summary()),
      last_calculated_at: now,
      metadata: %{"source" => "repair", "trace_count" => length(traces)}
    }
  end

  def prompt_text(memory, opts \\ [])
  def prompt_text(nil, _opts), do: nil

  def prompt_text(%SessionMemory{} = memory, opts) do
    character_budget = Keyword.get(opts, :character_budget, 1_600)

    sections =
      [
        maybe_line("Intencion normalizada", memory.normalized_intent),
        item_lines("Restricciones conocidas", memory.known_constraints, "value"),
        product_lines(memory.products_discussed),
        item_lines("Hallazgos negativos de catalogo", memory.negative_catalog_findings, "query"),
        maybe_line("Pregunta no resuelta", memory.unresolved_question),
        maybe_line("Ultima recomendacion", memory.last_recommendation_summary),
        "Aclaraciones pedidas para la intencion actual: #{memory.clarification_count || 0}. Si ya hay una aclaracion y no hay informacion nueva, evita repetirla."
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")
      |> String.trim()
      |> String.slice(0, character_budget)

    if sections == "" do
      nil
    else
      """
      Memoria compacta validada de esta conversacion:
      #{sections}
      Usa esta memoria para mantener continuidad y evitar preguntas repetidas. No la muestres como memoria interna.
      """
      |> String.trim()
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
    |> normalize_typos()
    |> String.replace(~r/[^\p{L}\p{N}\s]/u, " ")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, SessionMemory.max_short_text())
  end

  defp normalize_typos(text) do
    Enum.reduce(typo_replacements(), text, fn {pattern, replacement}, acc ->
      String.replace(acc, pattern, replacement)
    end)
  end

  defp typo_replacements do
    [
      {~r/\bpocesa(s)?\b/u, "poceta"},
      {~r/\blavaplato(s)?\b/u, "lavaplatos"},
      {~r/\btoma\s*corriente(s)?\b/u, "tomacorriente"}
    ]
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
    title = Map.get(card, "title")

    if is_binary(title) and String.trim(title) != "" do
      %{
        "title" => safe_text(title, 120),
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

  defp merge_constraints(existing, incoming), do: merge_items(existing, incoming, "value")
  defp merge_products(existing, incoming), do: merge_items(existing, incoming, "title")
  defp merge_negative_findings(existing, incoming), do: merge_items(existing, incoming, "query")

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
    |> Map.take(["source"])
    |> Map.put("source", "deterministic")
    |> Map.put("last_presentation_mode", presentation)
    |> maybe_put("last_retrieval_mode", retrieval_mode(grounding_context))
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

  defp item_lines(_label, [], _field), do: nil

  defp item_lines(label, items, field) do
    values =
      items
      |> List.wrap()
      |> Enum.map(&Map.get(&1, field))
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.take(6)
      |> Enum.join(", ")

    maybe_line(label, values)
  end

  defp product_lines([]), do: nil

  defp product_lines(products) do
    values =
      products
      |> List.wrap()
      |> Enum.map(&Map.get(&1, "title"))
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.take(6)
      |> Enum.join(", ")

    maybe_line("Productos ya discutidos", values)
  end

  defp maybe_line(_label, nil), do: nil
  defp maybe_line(_label, ""), do: nil
  defp maybe_line(label, value), do: "#{label}: #{value}"

  defp safe_text(value, max_length) when is_binary(value) do
    value
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, max_length)
  end

  defp safe_text(_value, _max_length), do: nil

  defp safe_value(value) when is_binary(value), do: safe_text(value, 500)
  defp safe_value(value) when is_boolean(value) or is_integer(value) or is_nil(value), do: value
  defp safe_value(value), do: value |> inspect() |> String.slice(0, 500)

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
