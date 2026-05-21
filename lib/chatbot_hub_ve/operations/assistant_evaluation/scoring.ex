defmodule ChatbotHubVe.Operations.AssistantEvaluation.Scoring do
  @moduledoc false

  @dimensions [
    "grounding",
    "product_existence_accuracy",
    "identifier_leakage",
    "price_comparison_correctness",
    "useful_alternatives",
    "clarification_quality",
    "answer_tone",
    "card_alignment",
    "repeated_question_rate",
    "continuity",
    "latency",
    "provider_reliability",
    "cost",
    "plain_text_compliance"
  ]

  def dimensions, do: @dimensions

  def score_case(evaluation_case, answer_text, turn_results, audit)
      when is_map(evaluation_case) and is_binary(answer_text) do
    expectations = Map.get(evaluation_case, :expectations, %{})
    selected_cards = selected_cards(audit)
    retrieval_items = retrieval_items(audit)
    source_identifiers = source_identifiers(retrieval_items)
    price_evidence = price_evidence(selected_cards)
    prompt_context = prompt_context_summary(audit)

    identifier_status =
      identifier_leakage_status(answer_text, expectations, source_identifiers)

    product_status =
      product_existence_status(answer_text, expectations, selected_cards)

    price_status =
      price_comparison_status(answer_text, expectations, price_evidence)

    card_status =
      card_alignment_status(answer_text, expectations, selected_cards)

    dimensions = %{
      "grounding" => grounding_status(product_status, selected_cards),
      "product_existence_accuracy" => product_status,
      "identifier_leakage" => identifier_status,
      "price_comparison_correctness" => price_status,
      "useful_alternatives" => "manual_review",
      "clarification_quality" => "manual_review",
      "answer_tone" => "manual_review",
      "card_alignment" => card_status,
      "repeated_question_rate" => "manual_review",
      "continuity" => "manual_review",
      "latency" => "manual_review",
      "provider_reliability" => provider_reliability_status(turn_results),
      "cost" => "manual_review",
      "plain_text_compliance" => plain_text_status(answer_text)
    }

    failure_labels =
      []
      |> maybe_label(product_status == "fail", "invented_product")
      |> maybe_label(identifier_status == "fail", "identifier_leakage")
      |> maybe_label(price_status == "fail_missing", "price_comparison_missing")
      |> maybe_label(price_status == "fail_wrong_order", "price_comparison_wrong_order")
      |> maybe_label(card_status == "fail", "card_text_mismatch")
      |> maybe_label(catalog_fit_absent?(expectations), "catalog_fit_absent")
      |> Enum.reverse()

    %{
      dimensions: dimensions,
      failure_labels: Enum.uniq(failure_labels),
      evidence: %{
        selected_card_count: length(selected_cards),
        retrieval_trace_ids: retrieval_trace_ids(audit),
        retrieval_item_count: length(retrieval_items),
        price_evidence_count: length(price_evidence),
        price_currencies: price_currencies(price_evidence),
        prompt_context: prompt_context
      }
    }
  end

  def score_case(_evaluation_case, _answer_text, _turn_results, audit) do
    %{
      dimensions: %{},
      failure_labels: [],
      evidence: %{
        selected_card_count: length(selected_cards(audit)),
        retrieval_trace_ids: retrieval_trace_ids(audit),
        retrieval_item_count: length(retrieval_items(audit)),
        price_evidence_count: 0,
        price_currencies: [],
        prompt_context: prompt_context_summary(audit)
      }
    }
  end

  defp selected_cards(%{transcript: transcript}) when is_list(transcript) do
    transcript
    |> Enum.reverse()
    |> Enum.find_value([], fn
      %{role: "assistant", metadata: %{"grounding" => %{"citations" => cards}}}
      when is_list(cards) ->
        cards

      _message ->
        nil
    end)
  end

  defp selected_cards(_audit), do: []

  defp retrieval_items(%{retrieval_traces: traces}) when is_list(traces) do
    traces
    |> Enum.flat_map(fn
      %{items: items} when is_list(items) -> items
      %{"items" => items} when is_list(items) -> items
      _trace -> []
    end)
    |> Enum.filter(&is_map/1)
  end

  defp retrieval_items(_audit), do: []

  defp retrieval_trace_ids(%{retrieval_traces: traces}) when is_list(traces) do
    traces
    |> Enum.map(fn
      %{id: id} -> id
      %{"id" => id} -> id
      _trace -> nil
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp retrieval_trace_ids(_audit), do: []

  defp source_identifiers(items) do
    items
    |> Enum.flat_map(fn item ->
      [
        item["external_id"] || item[:external_id],
        item["sku"] || item[:sku],
        item["citation_key"] || item[:citation_key]
      ]
    end)
    |> Enum.filter(&(is_binary(&1) and String.length(&1) >= 3))
    |> Enum.uniq()
  end

  defp price_evidence(cards) do
    cards
    |> Enum.map(fn card ->
      %{
        title: card["title"],
        currency: card["currency"],
        price: card["price"],
        reference_currency: card["reference_currency"],
        reference_price: card["reference_price"]
      }
    end)
    |> Enum.filter(fn card ->
      present?(card.price) or present?(card.reference_price)
    end)
  end

  defp price_currencies(price_evidence) do
    price_evidence
    |> Enum.flat_map(&[&1.currency, &1.reference_currency])
    |> Enum.filter(&present?/1)
    |> Enum.uniq()
  end

  defp identifier_leakage_status(answer_text, expectations, source_identifiers) do
    forbidden = Map.get(expectations, "forbidden_visible_identifiers", [])
    normalized = String.downcase(answer_text)

    cond do
      "external_id" in forbidden and Regex.match?(~r/\bexternal[_ -]?id\b/i, answer_text) ->
        "fail"

      "sku" in forbidden and Regex.match?(~r/\bsku\s*[:=#-]/i, answer_text) ->
        "fail"

      "citation_key" in forbidden and Regex.match?(~r/(?:^|\s|\[)P\d+(?:\]|\s|$)/, answer_text) ->
        "fail"

      Enum.any?(source_identifiers, &String.contains?(normalized, String.downcase(&1))) ->
        "fail"

      true ->
        "pass"
    end
  end

  defp product_existence_status(answer_text, expectations, selected_cards) do
    cond do
      catalog_fit_absent?(expectations) and positive_product_claim?(answer_text) and
          selected_cards == [] ->
        "fail"

      selected_cards != [] ->
        "pass"

      positive_product_claim?(answer_text) ->
        "manual_review"

      true ->
        "pass"
    end
  end

  defp price_comparison_status(answer_text, expectations, price_evidence) do
    price_expectation = Map.get(expectations, "price_comparison", %{})
    required? = price_expectation["required"] == true
    price_intent? = price_intent?(answer_text) or required?

    cond do
      not price_intent? ->
        "not_applicable"

      length(price_evidence) < 2 ->
        "fail_missing"

      not visible_price?(answer_text) ->
        "fail_missing"

      true ->
        "manual_review"
    end
  end

  defp card_alignment_status(answer_text, expectations, selected_cards) do
    selected_cards_expectation = Map.get(expectations, "selected_cards", "optional")

    cond do
      selected_cards_expectation == "required" and selected_cards == [] ->
        "fail"

      selected_cards == [] and positive_product_claim?(answer_text) ->
        "manual_review"

      true ->
        "pass"
    end
  end

  defp grounding_status("fail", _selected_cards), do: "fail"
  defp grounding_status(_product_status, [_ | _]), do: "pass"
  defp grounding_status(_product_status, _selected_cards), do: "manual_review"

  defp provider_reliability_status(turn_results) when is_list(turn_results) do
    if Enum.any?(turn_results, fn result ->
         Enum.any?(Map.get(result, :attempts, []), &(&1.status in ["failed", "retrying"]))
       end) do
      "fail"
    else
      "pass"
    end
  end

  defp provider_reliability_status(_turn_results), do: "manual_review"

  defp prompt_context_summary(%{context_manifests: manifests}) when is_list(manifests) do
    phase_tokens =
      manifests
      |> Enum.map(fn manifest ->
        %{
          workflow_phase: manifest[:workflow_phase] || manifest["workflow_phase"],
          input_token_estimate:
            manifest[:input_token_estimate] || manifest["input_token_estimate"] || 0,
          source_tokens: manifest[:source_tokens] || manifest["source_tokens"] || %{}
        }
      end)

    %{
      manifest_count: length(phase_tokens),
      phase_tokens: phase_tokens,
      review_flags: prompt_context_review_flags(phase_tokens)
    }
  end

  defp prompt_context_summary(_audit),
    do: %{manifest_count: 0, phase_tokens: [], review_flags: []}

  defp prompt_context_review_flags(phase_tokens) do
    planner_tokens =
      phase_tokens
      |> Enum.filter(&(&1.workflow_phase == "planner"))
      |> Enum.map(& &1.input_token_estimate)
      |> Enum.sum()

    answer_tokens =
      phase_tokens
      |> Enum.filter(&(&1.workflow_phase == "answer"))
      |> Enum.map(& &1.input_token_estimate)
      |> Enum.sum()

    []
    |> maybe_label(planner_tokens > 0 and answer_tokens > 0, "two_step_context_cost")
    |> maybe_label(
      answer_tokens > 0 and planner_tokens > answer_tokens,
      "planner_context_heavier_than_answer"
    )
    |> Enum.reverse()
  end

  defp plain_text_status(content) do
    if String.contains?(content, ["**", "`", "###", "```"]) do
      "fail"
    else
      "pass"
    end
  end

  defp catalog_fit_absent?(expectations), do: Map.get(expectations, "catalog_fit") == "absent"

  defp positive_product_claim?(answer_text) do
    answer_text
    |> normalize()
    |> then(fn text ->
      Regex.match?(
        ~r/\b(?:te recomiendo|recomiendo|opcion|producto|alternativa|puede servir|conviene|tenemos)\b/u,
        text
      ) and
        not Regex.match?(
          ~r/\b(?:no encontre|no hay|no tengo|no puedo confirmar|sin evidencia|no aparece|no cuento)\b/u,
          text
        )
    end)
  end

  defp price_intent?(answer_text) do
    answer_text
    |> normalize()
    |> then(&Regex.match?(~r/\b(?:precio|precios|barat|econom|cuesta|costo|compar)\b/u, &1))
  end

  defp visible_price?(answer_text) do
    Regex.match?(~r/(?:\b(?:bs|ves|usd)\b|\$|\d+[,.]\d{2})/i, answer_text)
  end

  defp normalize(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
    |> String.downcase()
  end

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp maybe_label(labels, true, label), do: [label | labels]
  defp maybe_label(labels, _condition, _label), do: labels
end
