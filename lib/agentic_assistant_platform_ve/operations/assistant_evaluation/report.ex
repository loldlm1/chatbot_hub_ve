defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Report do
  @moduledoc false

  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.AttemptRuntimeDiagnostics
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Phase50Diagnostics

  @spec build(map(), [map()], keyword()) :: map()
  def build(prepared, results, opts \\ []) when is_map(prepared) and is_list(results) do
    usage = aggregate_usage(results)
    prompt_context_review = prompt_context_review(results)
    attempt_runtime_review = attempt_runtime_review(results)

    %{
      generated_at: DateTime.utc_now(:second),
      evaluation_kind: Map.get(prepared, :evaluation_kind, "corpus"),
      dry_run: false,
      tenant_public_id: prepared.tenant_public_id,
      origin: prepared.origin,
      runner: "widget_turn",
      corpus: safe_corpus(prepared),
      staging_baseline: Map.get(prepared, :staging_baseline),
      planned_cases: length(prepared.cases),
      completed_cases: Enum.count(results, &(&1.status == "succeeded")),
      failed_cases: Enum.count(results, &(&1.status == "failed")),
      max_provider_requests: Map.get(prepared, :max_provider_requests),
      rpm_limit: prepared.rpm_limit,
      usage: usage,
      failures_by_label: failures_by_label(results),
      prompt_context_review: prompt_context_review,
      attempt_runtime_review: attempt_runtime_review,
      phase_50_review:
        Phase50Diagnostics.build(
          prepared,
          usage,
          prompt_context_review,
          attempt_runtime_review
        ),
      cases: Enum.map(results, &safe_case_result/1),
      metadata: %{
        report_version: 2,
        source: Keyword.get(opts, :source, "assistant.evaluate")
      }
    }
  end

  # sobelow_skip ["Traversal.FileModule"]
  @spec write(map(), keyword()) :: {:ok, Path.t()}
  def write(report, opts \\ []) when is_map(report) do
    report_dir = Keyword.get(opts, :report_dir, "tmp/assistant_evaluation")
    File.mkdir_p!(report_dir)

    path =
      Path.join(report_dir, "assistant-evaluation-#{timestamp_slug()}-#{report_id(report)}.json")

    File.write!(path, Jason.encode_to_iodata!(report, pretty: true))
    {:ok, path}
  end

  defp safe_corpus(%{corpora: corpora}) when is_list(corpora) do
    Enum.map(corpora, fn corpus ->
      Map.take(corpus, [:id, :version, :track, :scenario_count])
    end)
  end

  defp safe_corpus(%{corpus: corpus}) when is_map(corpus) do
    Map.take(corpus, [:id, :version, :track, :scenario_count])
  end

  defp safe_corpus(_prepared), do: nil

  defp aggregate_usage(results) do
    initial = %{
      input_tokens: 0,
      output_tokens: 0,
      estimated_cost_micros: 0,
      provider_actual_cost_micros: 0
    }

    Enum.reduce(results, initial, fn result, usage ->
      result_usage = result[:usage] || %{}
      route_totals = get_in(result, [:route_diagnostics, :totals]) || %{}

      %{
        input_tokens: usage.input_tokens + (result_usage[:input_tokens] || 0),
        output_tokens: usage.output_tokens + (result_usage[:output_tokens] || 0),
        estimated_cost_micros:
          usage.estimated_cost_micros +
            safe_integer(Map.get(route_totals, :estimated_cost_micros, 0)),
        provider_actual_cost_micros:
          usage.provider_actual_cost_micros +
            safe_integer(Map.get(route_totals, :provider_actual_cost_micros, 0))
      }
    end)
  end

  defp failures_by_label(results) do
    results
    |> Enum.flat_map(&Map.get(&1, :failure_labels, []))
    |> Enum.frequencies()
  end

  defp prompt_context_review(results) do
    flags =
      results
      |> Enum.flat_map(fn result ->
        result
        |> get_in([:scoring, :evidence, :prompt_context, :review_flags])
        |> List.wrap()
      end)
      |> Enum.frequencies()

    %{
      flags: flags,
      manifest_safety: aggregate_manifest_safety(results),
      workflow_state: aggregate_workflow_state_review(results)
    }
  end

  defp aggregate_manifest_safety(results) do
    proofs =
      results
      |> Enum.map(&get_in(&1, [:scoring, :evidence, :prompt_context, :manifest_proof]))
      |> Enum.filter(&is_map/1)

    totals =
      Enum.reduce(proofs, empty_manifest_safety(), fn proof, acc ->
        %{
          manifest_count: acc.manifest_count + proof_integer(proof, :manifest_count),
          layer_count: acc.layer_count + proof_integer(proof, :layer_count),
          message_count: acc.message_count + proof_integer(proof, :message_count),
          hashed_message_count:
            acc.hashed_message_count + proof_integer(proof, :hashed_message_count),
          tier_hash_count: acc.tier_hash_count + proof_integer(proof, :tier_hash_count),
          unsafe_content_field_count:
            acc.unsafe_content_field_count +
              proof_integer(proof, :unsafe_content_field_count),
          hash_only?: acc.hash_only? and proof_boolean(proof, :hash_only?),
          verified?: acc.verified? or proof_boolean(proof, :verified?)
        }
      end)

    if proofs == [], do: empty_manifest_safety(), else: totals
  end

  defp empty_manifest_safety do
    %{
      manifest_count: 0,
      layer_count: 0,
      message_count: 0,
      hashed_message_count: 0,
      tier_hash_count: 0,
      unsafe_content_field_count: 0,
      hash_only?: true,
      verified?: false
    }
  end

  defp proof_integer(proof, key) do
    proof
    |> Map.get(key, Map.get(proof, Atom.to_string(key), 0))
    |> safe_integer()
  end

  defp proof_boolean(proof, key) do
    Map.get(proof, key, Map.get(proof, Atom.to_string(key), false)) == true
  end

  defp safe_case_result(result) do
    %{
      case_id: result.case_id,
      corpus_id: Map.get(result, :corpus_id),
      corpus_track: Map.get(result, :corpus_track),
      scenario_id: Map.get(result, :scenario_id),
      labels: Map.get(result, :labels, []),
      status: result.status,
      session_id: Map.get(result, :session_id),
      turn_ids: Map.get(result, :turn_ids, []),
      workflow_contract: result.workflow_contract,
      expertise_mode: Map.get(result, :expertise_mode),
      model: result.model,
      provider_requests: result.provider_requests,
      attempt_ids: result.attempt_ids,
      duration_ms: result.duration_ms,
      usage: result.usage,
      route_diagnostics: safe_route_diagnostics(result),
      attempt_runtime_diagnostics: safe_attempt_runtime_diagnostics(result),
      failure_labels: Map.get(result, :failure_labels, []),
      dimensions: get_in(result, [:scoring, :dimensions]) || %{},
      evidence: safe_evidence(get_in(result, [:scoring, :evidence]) || %{}),
      error_type: Map.get(result, :error_type)
    }
  end

  defp safe_evidence(evidence) do
    Map.take(evidence, [
      :selected_card_count,
      :retrieval_trace_ids,
      :retrieval_item_count,
      :price_evidence_count,
      :price_currencies,
      :compaction,
      :workflow_state,
      :prompt_context
    ])
  end

  defp safe_route_diagnostics(result) do
    case Map.get(result, :route_diagnostics) do
      %{routes: routes, totals: totals} when is_list(routes) and is_map(totals) ->
        %{routes: routes, totals: totals}

      %{"routes" => routes, "totals" => totals} when is_list(routes) and is_map(totals) ->
        %{routes: routes, totals: totals}

      _diagnostics ->
        %{
          routes: [],
          totals: %{
            route_count: 0,
            attempts: 0,
            succeeded: 0,
            failed: 0,
            timeout_count: 0,
            invalid_response_count: 0,
            fallback_count: 0,
            structured_retry_count: 0,
            input_tokens: 0,
            output_tokens: 0,
            estimated_cost_micros: 0,
            provider_actual_cost_micros: 0
          }
        }
    end
  end

  defp attempt_runtime_review(results) do
    results
    |> Enum.map(&Map.get(&1, :attempt_runtime_diagnostics))
    |> AttemptRuntimeDiagnostics.aggregate()
  end

  defp safe_attempt_runtime_diagnostics(result) do
    case Map.get(result, :attempt_runtime_diagnostics) do
      %{rows: rows, totals: totals} when is_list(rows) and is_map(totals) ->
        %{rows: rows, totals: totals}

      %{"rows" => rows, "totals" => totals} when is_list(rows) and is_map(totals) ->
        %{rows: rows, totals: totals}

      _diagnostics ->
        %{rows: [], totals: AttemptRuntimeDiagnostics.build([]).totals}
    end
  end

  defp aggregate_workflow_state_review(results) do
    prompt_contexts =
      results
      |> Enum.map(&get_in(&1, [:scoring, :evidence, :prompt_context]))
      |> Enum.filter(&is_map/1)

    chain_summaries =
      results
      |> Enum.map(&get_in(&1, [:scoring, :evidence, :workflow_state]))
      |> Enum.filter(&is_map/1)

    %{
      prompt_layer_tokens_by_phase: aggregate_prompt_layer_tokens(prompt_contexts),
      prompt_layer_tokens_by_tier_and_phase: aggregate_prompt_layer_tier_tokens(prompt_contexts),
      prompt_layer_total_tokens:
        prompt_contexts
        |> Enum.map(&get_in(&1, [:workflow_state, :total_tokens]))
        |> Enum.map(&safe_integer/1)
        |> Enum.sum(),
      source_token_comparison: aggregate_source_token_comparison(prompt_contexts),
      snapshot_count:
        chain_summaries
        |> Enum.map(&Map.get(&1, :snapshot_count, 0))
        |> Enum.map(&safe_integer/1)
        |> Enum.sum(),
      max_tool_round_count:
        chain_summaries
        |> Enum.map(&Map.get(&1, :tool_round_count))
        |> Enum.filter(&is_integer/1)
        |> Enum.max(fn -> 0 end),
      max_planner_attempts_used:
        chain_summaries
        |> Enum.map(&Map.get(&1, :max_planner_attempts_used))
        |> Enum.filter(&is_integer/1)
        |> Enum.max(fn -> 0 end),
      max_planner_attempt_budget:
        chain_summaries
        |> Enum.map(&Map.get(&1, :max_planner_attempt_budget))
        |> Enum.filter(&is_integer/1)
        |> Enum.max(fn -> 0 end),
      planner_stages:
        chain_summaries
        |> Enum.flat_map(&List.wrap(Map.get(&1, :planner_stages, [])))
        |> Enum.uniq(),
      planner_stage_sequences:
        chain_summaries
        |> Enum.map(&List.wrap(Map.get(&1, :planner_stage_sequence, [])))
        |> Enum.reject(&(&1 == [])),
      evidence_judgements:
        chain_summaries
        |> Enum.flat_map(&List.wrap(Map.get(&1, :evidence_judgements, [])))
        |> Enum.uniq(),
      query_revision_count:
        chain_summaries
        |> Enum.map(&Map.get(&1, :query_revision_count, 0))
        |> Enum.map(&safe_integer/1)
        |> Enum.sum(),
      evidence_statuses:
        chain_summaries
        |> Enum.flat_map(&List.wrap(Map.get(&1, :evidence_statuses, [])))
        |> Enum.uniq(),
      server_retrieval_statuses:
        chain_summaries
        |> Enum.flat_map(&List.wrap(Map.get(&1, :server_retrieval_statuses, [])))
        |> Enum.uniq(),
      terminal_reasons:
        chain_summaries
        |> Enum.flat_map(&List.wrap(Map.get(&1, :terminal_reasons, [])))
        |> Enum.uniq()
    }
  end

  defp aggregate_prompt_layer_tokens(prompt_contexts) do
    prompt_contexts
    |> Enum.flat_map(&(get_in(&1, [:workflow_state, :phases]) || []))
    |> Enum.group_by(&Map.get(&1, :workflow_phase))
    |> Map.new(fn {phase, rows} ->
      {phase, Enum.sum(Enum.map(rows, &safe_integer(Map.get(&1, :tokens))))}
    end)
  end

  defp aggregate_prompt_layer_tier_tokens(prompt_contexts) do
    prompt_contexts
    |> Enum.map(&Map.get(&1, :tier_tokens_by_phase, %{}))
    |> Enum.reduce(%{}, fn tier_tokens_by_phase, totals ->
      Enum.reduce(tier_tokens_by_phase, totals, fn {phase, tier_tokens}, acc ->
        Map.update(acc, phase, safe_tier_tokens(tier_tokens), fn current ->
          merge_tier_tokens(current, tier_tokens)
        end)
      end)
    end)
  end

  defp safe_tier_tokens(tokens) when is_map(tokens) do
    tokens
    |> Map.take(["stable", "context", "volatile"])
    |> Map.new(fn {tier, value} -> {tier, safe_integer(value)} end)
    |> Enum.reject(fn {_tier, value} -> value <= 0 end)
    |> Map.new()
  end

  defp safe_tier_tokens(_tokens), do: %{}

  defp merge_tier_tokens(left, right) do
    right
    |> safe_tier_tokens()
    |> Enum.reduce(safe_tier_tokens(left), fn {tier, value}, acc ->
      Map.update(acc, tier, value, &(&1 + value))
    end)
  end

  defp aggregate_source_token_comparison(prompt_contexts) do
    prompt_contexts
    |> Enum.flat_map(&Map.get(&1, :source_token_comparison, []))
    |> Enum.group_by(&Map.get(&1, :workflow_phase))
    |> Map.new(fn {phase, rows} ->
      {phase,
       %{
         total_source_tokens: sum_key(rows, :total_source_tokens),
         without_workflow_state_tokens: sum_key(rows, :without_workflow_state_tokens),
         workflow_state_tokens: sum_key(rows, :workflow_state_tokens),
         delta_tokens: sum_key(rows, :delta_tokens)
       }}
    end)
  end

  defp sum_key(rows, key) do
    rows
    |> Enum.map(&Map.get(&1, key))
    |> Enum.map(&safe_integer/1)
    |> Enum.sum()
  end

  defp safe_integer(value) when is_integer(value), do: value

  defp safe_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> 0
    end
  end

  defp safe_integer(_value), do: 0

  defp timestamp_slug do
    DateTime.utc_now(:second)
    |> DateTime.to_iso8601(:basic)
    |> String.replace(~r/[^0-9A-Za-z]/, "")
  end

  defp report_id(%{tenant_public_id: tenant_public_id}) when is_binary(tenant_public_id) do
    tenant_public_id
    |> String.replace(~r/[^A-Za-z0-9_-]/, "_")
    |> String.slice(0, 40)
  end

  defp report_id(_report), do: "run"
end
