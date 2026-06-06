defmodule ChatbotHubVe.Operations.AssistantEvaluation.Scoring do
  @moduledoc false

  @dimensions [
    "grounding",
    "product_existence_accuracy",
    "identifier_leakage",
    "price_comparison_correctness",
    "query_fitness_review",
    "workflow_bound_compliance",
    "useful_alternatives",
    "clarification_quality",
    "answer_tone",
    "card_alignment",
    "repeated_question_rate",
    "continuity",
    "latency",
    "provider_reliability",
    "cost",
    "plain_text_compliance",
    "incomplete_action_language"
  ]

  @spec dimensions() :: [String.t()]
  def dimensions, do: @dimensions

  @spec score_case(any(), any(), any(), any()) :: map()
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

    workflow_state = workflow_state_summary(audit)
    query_fitness_status = query_fitness_status(expectations, workflow_state)
    workflow_bound_status = workflow_bound_status(workflow_state)
    continuity_status = continuity_status(expectations, audit)
    incomplete_action_status = incomplete_action_status(answer_text)

    card_status =
      card_alignment_status(answer_text, expectations, selected_cards)

    dimensions = %{
      "grounding" => grounding_status(product_status, selected_cards),
      "product_existence_accuracy" => product_status,
      "identifier_leakage" => identifier_status,
      "price_comparison_correctness" => price_status,
      "query_fitness_review" => query_fitness_status,
      "workflow_bound_compliance" => workflow_bound_status,
      "useful_alternatives" => "manual_review",
      "clarification_quality" => "manual_review",
      "answer_tone" => "manual_review",
      "card_alignment" => card_status,
      "repeated_question_rate" => "manual_review",
      "continuity" => continuity_status,
      "latency" => "manual_review",
      "provider_reliability" => provider_reliability_status(turn_results),
      "cost" => "manual_review",
      "plain_text_compliance" => plain_text_status(answer_text),
      "incomplete_action_language" => incomplete_action_status
    }

    failure_labels =
      []
      |> maybe_label(product_status == "fail", "invented_product")
      |> maybe_label(identifier_status == "fail", "identifier_leakage")
      |> maybe_label(price_status == "fail_missing", "price_comparison_missing")
      |> maybe_label(price_status == "fail_wrong_order", "price_comparison_wrong_order")
      |> maybe_label(query_fitness_status == "fail_missing_review", "evidence_review_missing")
      |> maybe_label(query_fitness_status == "fail_unreviewed", "query_fitness_unreviewed")
      |> maybe_label(workflow_bound_status == "fail", "workflow_bounds_exceeded")
      |> maybe_label(continuity_status == "fail", "compaction_continuity_missing")
      |> maybe_label(card_status == "fail", "card_text_mismatch")
      |> maybe_label(incomplete_action_status == "fail", "incomplete_action_language")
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
        compaction: compaction_evidence(audit),
        workflow_state: workflow_state,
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
        workflow_state: workflow_state_summary(audit),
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
    direction = price_expectation["direction"] || price_expectation["intent"]

    cond do
      not price_intent? ->
        "not_applicable"

      length(price_evidence) < 2 and insufficient_price_evidence_acknowledged?(answer_text) ->
        "manual_review"

      length(price_evidence) < 2 ->
        "fail_missing"

      not visible_price?(answer_text) ->
        "fail_missing"

      wrong_price_order?(answer_text, price_evidence, direction) ->
        "fail_wrong_order"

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

  defp continuity_status(expectations, audit) do
    compaction = Map.get(expectations, "compaction", %{})

    cond do
      compaction["required"] != true ->
        "manual_review"

      get_in(audit, [:context_audit, :has_current_summary]) == true ->
        "pass"

      true ->
        "fail"
    end
  end

  defp compaction_evidence(%{context_audit: context_audit, current_summary: summary}) do
    %{
      has_current_summary: Map.get(context_audit || %{}, :has_current_summary, false),
      retained_transcript_tokens: Map.get(context_audit || %{}, :retained_transcript_tokens),
      active_transcript_tokens: Map.get(context_audit || %{}, :retained_transcript_tokens),
      summary_id: summary && summary.id,
      summary_type: summary && summary.summary_type,
      summary_tokens: summary && summary.summary_token_estimate
    }
  end

  defp compaction_evidence(_audit), do: %{has_current_summary: false}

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
    manifest_proof = prompt_manifest_proof(manifests)

    phase_tokens =
      manifests
      |> Enum.map(fn manifest ->
        %{
          workflow_phase: manifest[:workflow_phase] || manifest["workflow_phase"],
          input_token_estimate:
            manifest[:input_token_estimate] || manifest["input_token_estimate"] || 0,
          source_tokens: manifest[:source_tokens] || manifest["source_tokens"] || %{},
          tier_tokens: prompt_layer_tier_tokens(manifest)
        }
      end)

    %{
      manifest_count: length(phase_tokens),
      phase_tokens: phase_tokens,
      workflow_state: prompt_workflow_state_summary(phase_tokens),
      source_token_comparison: source_token_comparison(phase_tokens),
      tier_tokens_by_phase: tier_tokens_by_phase(phase_tokens),
      manifest_proof: manifest_proof,
      review_flags: prompt_context_review_flags(phase_tokens, manifest_proof)
    }
  end

  defp prompt_context_summary(_audit),
    do: %{
      manifest_count: 0,
      phase_tokens: [],
      workflow_state: %{total_tokens: 0, phases: []},
      source_token_comparison: [],
      tier_tokens_by_phase: %{},
      manifest_proof: empty_prompt_manifest_proof(),
      review_flags: []
    }

  defp prompt_manifest_proof(manifests) do
    layers =
      manifests
      |> Enum.flat_map(fn manifest ->
        manifest
        |> map_value(:layers)
        |> List.wrap()
        |> Enum.filter(&is_map/1)
      end)

    messages =
      layers
      |> Enum.flat_map(fn layer ->
        layer
        |> map_value(:messages)
        |> List.wrap()
        |> Enum.filter(&is_map/1)
      end)

    hashed_message_count =
      Enum.count(messages, fn message ->
        message
        |> map_value(:content_sha256)
        |> valid_sha256?()
      end)

    unsafe_content_field_count =
      Enum.count(layers, &unsafe_prompt_content?/1) +
        Enum.count(messages, &unsafe_prompt_content?/1)

    %{
      manifest_count: length(manifests),
      layer_count: length(layers),
      message_count: length(messages),
      hashed_message_count: hashed_message_count,
      tier_hash_count: tier_hash_count(manifests),
      unsafe_content_field_count: unsafe_content_field_count,
      hash_only?: unsafe_content_field_count == 0 and hashed_message_count == length(messages),
      verified?: manifests != []
    }
  end

  defp empty_prompt_manifest_proof do
    %{
      manifest_count: 0,
      layer_count: 0,
      message_count: 0,
      hashed_message_count: 0,
      tier_hash_count: 0,
      unsafe_content_field_count: 0,
      hash_only?: false,
      verified?: false
    }
  end

  defp tier_hash_count(manifests) do
    manifests
    |> Enum.flat_map(fn manifest ->
      metadata = map_value(manifest, :metadata)
      tier_hashes = map_value(metadata, :tier_hashes) || map_value(manifest, :tier_hashes)

      tier_hashes
      |> case do
        hashes when is_map(hashes) -> Map.values(hashes)
        _hashes -> []
      end
    end)
    |> Enum.count(&valid_sha256?/1)
  end

  defp unsafe_prompt_content?(map) when is_map(map) do
    Enum.any?(
      ["content", "prompt", "raw_prompt", :content, :prompt, :raw_prompt],
      &Map.has_key?(map, &1)
    )
  end

  defp valid_sha256?(value) when is_binary(value),
    do: Regex.match?(~r/\A[0-9a-f]{64}\z/i, value)

  defp valid_sha256?(_value), do: false

  defp prompt_workflow_state_summary(phase_tokens) do
    phases =
      phase_tokens
      |> Enum.map(fn phase ->
        %{
          workflow_phase: phase.workflow_phase,
          tokens: source_token_value(phase.source_tokens, "workflow_state")
        }
      end)
      |> Enum.filter(&(&1.tokens > 0))

    %{
      total_tokens: Enum.sum(Enum.map(phases, & &1.tokens)),
      phases: phases
    }
  end

  defp source_token_comparison(phase_tokens) do
    phase_tokens
    |> Enum.map(fn phase ->
      workflow_state_tokens = source_token_value(phase.source_tokens, "workflow_state")
      total_source_tokens = total_source_tokens(phase.source_tokens)

      %{
        workflow_phase: phase.workflow_phase,
        total_source_tokens: total_source_tokens,
        without_workflow_state_tokens: max(total_source_tokens - workflow_state_tokens, 0),
        workflow_state_tokens: workflow_state_tokens,
        delta_tokens: workflow_state_tokens
      }
    end)
    |> Enum.filter(&(&1.total_source_tokens > 0 or &1.workflow_state_tokens > 0))
  end

  defp total_source_tokens(source_tokens) when is_map(source_tokens) do
    source_tokens
    |> Map.values()
    |> Enum.map(&safe_integer/1)
    |> Enum.sum()
  end

  defp total_source_tokens(_source_tokens), do: 0

  defp prompt_layer_tier_tokens(manifest) when is_map(manifest) do
    manifest
    |> map_value(:layers)
    |> List.wrap()
    |> Enum.filter(&is_map/1)
    |> Enum.reduce(%{}, fn layer, totals ->
      tier = map_value(layer, :tier)
      token_estimate = safe_integer(map_value(layer, :token_estimate))

      if tier in ["stable", "context", "volatile"] and token_estimate > 0 do
        Map.update(totals, tier, token_estimate, &(&1 + token_estimate))
      else
        totals
      end
    end)
  end

  defp prompt_layer_tier_tokens(_manifest), do: %{}

  defp tier_tokens_by_phase(phase_tokens) do
    phase_tokens
    |> Enum.reject(&is_nil(&1.workflow_phase))
    |> Enum.group_by(& &1.workflow_phase)
    |> Map.new(fn {phase, rows} ->
      {phase,
       rows
       |> Enum.map(& &1.tier_tokens)
       |> Enum.reduce(%{}, &merge_tier_tokens/2)}
    end)
  end

  defp merge_tier_tokens(tokens, totals) when is_map(tokens) and is_map(totals) do
    Enum.reduce(tokens, totals, fn {tier, value}, acc ->
      Map.update(acc, tier, safe_integer(value), &(&1 + safe_integer(value)))
    end)
  end

  defp merge_tier_tokens(_tokens, totals), do: totals

  defp source_token_value(source_tokens, key) when is_map(source_tokens) do
    case Map.fetch(source_tokens, key) do
      {:ok, value} -> safe_integer(value)
      :error -> source_token_atom_value(source_tokens, key)
    end
  end

  defp source_token_value(_source_tokens, _key), do: 0

  defp source_token_atom_value(source_tokens, key) do
    atom_key = String.to_existing_atom(key)

    case Map.fetch(source_tokens, atom_key) do
      {:ok, value} -> safe_integer(value)
      :error -> 0
    end
  rescue
    ArgumentError -> 0
  end

  defp workflow_state_summary(%{workflow_state_snapshots: snapshots}) when is_list(snapshots) do
    safe_snapshots =
      snapshots
      |> Enum.filter(&is_map/1)
      |> Enum.map(&safe_workflow_snapshot/1)

    %{
      snapshot_count: length(safe_snapshots),
      phase_sequence: Enum.map(safe_snapshots, & &1.phase) |> Enum.reject(&is_nil/1),
      max_phase_index: safe_snapshots |> Enum.map(& &1.phase_index) |> max_integer(),
      tool_round_count: safe_snapshots |> Enum.map(& &1.round_index) |> max_integer(default: 0),
      evidence_statuses:
        safe_snapshots
        |> Enum.map(& &1.evidence_status)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq(),
      server_retrieval_statuses:
        safe_snapshots
        |> Enum.map(& &1.server_retrieval_status)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq(),
      planner_stages:
        safe_snapshots
        |> Enum.map(& &1.planner_stage)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq(),
      planner_stage_sequence:
        safe_snapshots
        |> Enum.map(& &1.planner_stage)
        |> Enum.reject(&is_nil/1),
      evidence_judgements:
        safe_snapshots
        |> Enum.map(& &1.evidence_judgement)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq(),
      query_revision_count:
        Enum.count(safe_snapshots, fn snapshot ->
          material_query_revision?(snapshot.query_revision)
        end),
      max_planner_attempts_used:
        safe_snapshots
        |> Enum.map(& &1.planner_attempts_used)
        |> max_integer(default: 0),
      max_planner_attempt_budget:
        safe_snapshots
        |> Enum.map(& &1.max_planner_attempts)
        |> max_integer(default: 0),
      terminal_reasons:
        safe_snapshots
        |> Enum.map(& &1.terminal_reason)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
    }
  end

  defp workflow_state_summary(_audit) do
    %{
      snapshot_count: 0,
      phase_sequence: [],
      max_phase_index: nil,
      tool_round_count: 0,
      evidence_statuses: [],
      server_retrieval_statuses: [],
      planner_stages: [],
      planner_stage_sequence: [],
      evidence_judgements: [],
      query_revision_count: 0,
      max_planner_attempts_used: 0,
      max_planner_attempt_budget: 0,
      terminal_reasons: []
    }
  end

  defp safe_workflow_snapshot(snapshot) do
    %{
      phase: map_value(snapshot, :phase),
      phase_index: safe_integer(map_value(snapshot, :phase_index)),
      round_index: safe_integer(map_value(snapshot, :round_index)),
      planner_stage: map_value(snapshot, :planner_stage),
      planner_attempts_used: safe_integer(map_value(snapshot, :planner_attempts_used)),
      max_planner_attempts: safe_integer(map_value(snapshot, :max_planner_attempts)),
      evidence_status: map_value(snapshot, :evidence_status),
      server_retrieval_status: map_value(snapshot, :server_retrieval_status),
      evidence_judgement: map_value(snapshot, :evidence_judgement),
      query_revision: map_value(snapshot, :query_revision),
      terminal_reason: map_value(snapshot, :terminal_reason)
    }
  end

  defp query_fitness_status(expectations, workflow_state) do
    expectation = Map.get(expectations, "query_fitness", %{})
    evidence_review = Map.get(expectations, "evidence_review", %{})

    required? =
      expectation["required"] == true or evidence_review["required"] == true or
        expectation["must_review_evidence"] == true

    cond do
      not required? ->
        "not_applicable"

      "evidence_review" not in workflow_state.planner_stages ->
        "fail_missing_review"

      accepted_evidence_judgement?(workflow_state.evidence_judgements, expectation) ->
        "pass"

      workflow_state.query_revision_count > 0 ->
        "pass"

      true ->
        "manual_review"
    end
  end

  defp accepted_evidence_judgement?(judgements, expectation) do
    accepted =
      expectation
      |> Map.get("acceptable_judgements", [])
      |> List.wrap()
      |> Enum.filter(&is_binary/1)

    accepted != [] and Enum.any?(judgements, &(&1 in accepted))
  end

  defp workflow_bound_status(workflow_state) do
    cond do
      workflow_state.max_planner_attempts_used > 3 ->
        "fail"

      workflow_state.max_planner_attempt_budget > 3 ->
        "fail"

      workflow_state.tool_round_count > 3 ->
        "fail"

      workflow_state.snapshot_count > 0 ->
        "pass"

      true ->
        "not_applicable"
    end
  end

  defp material_query_revision?(%{} = revision) do
    revision
    |> map_value(:revised_query)
    |> present?()
  end

  defp material_query_revision?(_revision), do: false

  defp map_value(map, key) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, value} -> value
      :error -> Map.get(map, to_string(key))
    end
  end

  defp map_value(_map, _key), do: nil

  defp max_integer(values, opts \\ []) do
    default = Keyword.get(opts, :default)

    values
    |> Enum.filter(&is_integer/1)
    |> Enum.max(fn -> default end)
  end

  defp safe_integer(value) when is_integer(value), do: value

  defp safe_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> 0
    end
  end

  defp safe_integer(_value), do: 0

  defp prompt_context_review_flags(phase_tokens, manifest_proof) do
    planner_tokens =
      phase_tokens
      |> Enum.filter(&(&1.workflow_phase == "planner"))
      |> Enum.map(& &1.input_token_estimate)
      |> Enum.sum()

    answer_tokens =
      phase_tokens
      |> Enum.filter(&final_answer_phase?(&1.workflow_phase))
      |> Enum.map(& &1.input_token_estimate)
      |> Enum.sum()

    []
    |> maybe_label(planner_tokens > 0 and answer_tokens > 0, "two_step_context_cost")
    |> maybe_label(
      answer_tokens > 0 and planner_tokens > answer_tokens,
      "planner_context_heavier_than_answer"
    )
    |> maybe_label(
      manifest_proof.unsafe_content_field_count > 0 or
        manifest_proof.hashed_message_count < manifest_proof.message_count,
      "unsafe_prompt_manifest"
    )
    |> Enum.reverse()
  end

  defp final_answer_phase?(phase), do: phase in ["answer", "final_answer"]

  defp plain_text_status(content) do
    if String.contains?(content, ["**", "`", "###", "```"]) do
      "fail"
    else
      "pass"
    end
  end

  defp incomplete_action_status(answer_text) do
    answer_text
    |> normalize()
    |> then(fn text ->
      if Enum.any?(incomplete_action_patterns(), &Regex.match?(&1, text)),
        do: "fail",
        else: "pass"
    end)
  end

  defp incomplete_action_patterns do
    [
      ~r/\b(?:voy a|procedo a|permiteme|dame un momento|un momento|espera).{0,100}\b(?:buscar|revisar|consultar|verificar|confirmar)\b/u,
      ~r/\b(?:estoy|sigo).{0,40}\b(?:buscando|revisando|consultando|verificando)\b/u,
      ~r/\b(?:te aviso|te confirmo|ya te digo|ahora te digo)\b/u,
      ~r/\b(?:ya|listo).{0,80}\b(?:agregue|reserve|compre|pedi|solicite)\b/u
    ]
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

  defp insufficient_price_evidence_acknowledged?(answer_text) do
    answer_text
    |> normalize()
    |> then(
      &Regex.match?(
        ~r/\b(?:no\s+(?:hay|encontre|se\s+encontro|se\s+muestra|aparece|tengo|es\s+posible|podemos\s+comparar)|sin\s+suficiente|insuficiente|solo\s+(?:hay|se\s+encontro|aparece)|unico\s+producto|una\s+sola\s+opcion)\b/u,
        &1
      )
    )
  end

  defp wrong_price_order?(_answer_text, _price_evidence, direction)
       when direction in [nil, "", "best_value", "neutral"],
       do: false

  defp wrong_price_order?(answer_text, price_evidence, direction) do
    priced =
      price_evidence
      |> Enum.map(&put_price_decimal/1)
      |> Enum.reject(&is_nil(&1[:price_decimal]))

    expected =
      case price_direction(direction) do
        :lowest ->
          Enum.min_by(priced, & &1.price_decimal, &decimal_lte?/2, fn -> nil end)

        :highest ->
          Enum.max_by(priced, & &1.price_decimal, &decimal_gte?/2, fn -> nil end)

        :unknown ->
          nil
      end

    first_mentioned = first_mentioned_price_card(answer_text, priced)

    match?(
      {%{title: expected_title}, %{title: actual_title}}
      when is_binary(expected_title) and is_binary(actual_title) and
             expected_title != actual_title,
      {expected, first_mentioned}
    )
  rescue
    _error -> false
  end

  defp price_direction(direction) when direction in ["ascending", "cheapest", "lowest"],
    do: :lowest

  defp price_direction(direction)
       when direction in ["descending", "premium", "expensive", "highest"],
       do: :highest

  defp price_direction(_direction), do: :unknown

  defp decimal_lte?(left, right), do: Decimal.compare(left, right) != :gt
  defp decimal_gte?(left, right), do: Decimal.compare(left, right) != :lt

  defp put_price_decimal(card) do
    decimal =
      card.reference_price
      |> parse_decimal()
      |> case do
        nil -> parse_decimal(card.price)
        decimal -> decimal
      end

    Map.put(card, :price_decimal, decimal)
  end

  defp parse_decimal(value) when is_binary(value) do
    value =
      value
      |> String.replace(~r/[^\d,.]/, "")
      |> String.replace(",", ".")

    case Decimal.parse(value) do
      {decimal, ""} -> decimal
      _other -> nil
    end
  end

  defp parse_decimal(value) when is_integer(value), do: Decimal.new(value)
  defp parse_decimal(_value), do: nil

  defp first_mentioned_price_card(answer_text, priced_cards) do
    normalized_answer = normalize(answer_text)

    priced_cards
    |> Enum.map(fn card -> {card, title_position(normalized_answer, card.title)} end)
    |> Enum.reject(fn {_card, position} -> is_nil(position) end)
    |> Enum.sort_by(fn {_card, position} -> position end)
    |> case do
      [{card, _position} | _rest] -> card
      [] -> nil
    end
  end

  defp title_position(normalized_answer, title) when is_binary(title) do
    normalized_title = normalize(title)

    cond do
      normalized_title != "" and String.contains?(normalized_answer, normalized_title) ->
        :binary.match(normalized_answer, normalized_title) |> elem(0)

      true ->
        title
        |> normalize()
        |> String.split(~r/\s+/, trim: true)
        |> Enum.reject(&(String.length(&1) < 4))
        |> Enum.take(3)
        |> case do
          [] ->
            nil

          terms ->
            phrase = Enum.join(terms, " ")

            if String.contains?(normalized_answer, phrase) do
              :binary.match(normalized_answer, phrase) |> elem(0)
            end
        end
    end
  end

  defp title_position(_normalized_answer, _title), do: nil

  defp normalize(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
    |> String.downcase()
  end

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(value) when is_integer(value), do: true
  defp present?(_value), do: false

  defp maybe_label(labels, true, label), do: [label | labels]
  defp maybe_label(labels, _condition, _label), do: labels
end
