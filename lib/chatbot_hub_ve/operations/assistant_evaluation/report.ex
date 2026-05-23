defmodule ChatbotHubVe.Operations.AssistantEvaluation.Report do
  @moduledoc false

  def build(prepared, results, opts \\ []) when is_map(prepared) and is_list(results) do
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
      usage: aggregate_usage(results),
      failures_by_label: failures_by_label(results),
      prompt_context_review: prompt_context_review(results),
      cases: Enum.map(results, &safe_case_result/1),
      metadata: %{
        report_version: 1,
        source: Keyword.get(opts, :source, "assistant.evaluate")
      }
    }
  end

  # sobelow_skip ["Traversal.FileModule"]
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
    Enum.reduce(results, %{input_tokens: 0, output_tokens: 0}, fn result, usage ->
      result_usage = result[:usage] || %{}

      %{
        input_tokens: usage.input_tokens + (result_usage[:input_tokens] || 0),
        output_tokens: usage.output_tokens + (result_usage[:output_tokens] || 0)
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

    %{flags: flags}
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
      :prompt_context
    ])
  end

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
