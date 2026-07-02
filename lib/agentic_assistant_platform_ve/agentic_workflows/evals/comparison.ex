defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Comparison do
  @moduledoc """
  Builds safe old/new comparison metadata for activation gate decisions.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.VersionDiff
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Repo

  def build(candidate, assignment, opts \\ [])

  def build(%WorkflowVersion{} = candidate, nil, opts) do
    comparison =
      %{
        "mode" => "thresholds_only",
        "baseline_assignment_public_id" => nil,
        "candidate_version_public_id" => candidate.public_id,
        "candidate_graph_hash" => candidate.graph_hash,
        "candidate_compiled_hash" => candidate.compiled_hash,
        "eval_trends" => eval_trends(opts, nil)
      }
      |> reject_empty()

    safe_result(comparison)
  end

  def build(%WorkflowVersion{} = candidate, %Assignment{} = assignment, opts) do
    assignment = Repo.preload(assignment, :workflow_version)

    with %WorkflowVersion{} = baseline <- assignment.workflow_version,
         {:ok, diff} <- VersionDiff.compare_versions(baseline, candidate) do
      comparison =
        %{
          "mode" => "active_assignment",
          "baseline_assignment_public_id" => assignment.public_id,
          "baseline_version_public_id" => baseline.public_id,
          "candidate_version_public_id" => candidate.public_id,
          "changed_graph_hash" => baseline.graph_hash != candidate.graph_hash,
          "changed_compiled_hash" => baseline.compiled_hash != candidate.compiled_hash,
          "activation_changes" => activation_changes(diff, baseline, candidate),
          "eval_trends" => eval_trends(opts, assignment),
          "diff_summary" => %{
            "same_version" => diff.summary.same_version?,
            "added_count" => diff.summary.added_count,
            "removed_count" => diff.summary.removed_count,
            "changed_count" => diff.summary.changed_count,
            "activation_relevant_count" => diff.summary.activation_relevant_count
          }
        }
        |> reject_empty()

      safe_result(comparison)
    else
      _error -> {:error, :baseline_comparison_failed}
    end
  end

  def build(_candidate, _assignment, _opts), do: {:error, :not_found}

  defp safe_result(%{} = comparison) do
    if ArtifactSafety.safe?(comparison), do: {:ok, comparison}, else: {:error, :unsafe_comparison}
  end

  defp activation_changes(diff, baseline, candidate) do
    %{
      "schema_refs" => group_summary(diff, "schemas"),
      "prompt_refs" => group_summary(diff, "prompts"),
      "tool_grants" => group_summary(diff, "tool_grants"),
      "policies" => group_summary(diff, "policies"),
      "model_route_policy_changed" =>
        normalized_map(baseline.model_route_policy) !=
          normalized_map(candidate.model_route_policy),
      "retrieval_policy_changed" => retrieval_policy(baseline) != retrieval_policy(candidate)
    }
  end

  defp group_summary(diff, key) do
    diff.groups
    |> Enum.find(&(&1.key == key))
    |> case do
      %{added: added, removed: removed, changed: changed} ->
        %{
          "added_count" => length(added),
          "removed_count" => length(removed),
          "changed_count" => length(changed)
        }

      _group ->
        %{"added_count" => 0, "removed_count" => 0, "changed_count" => 0}
    end
  end

  defp eval_trends(opts, assignment) do
    %{
      "candidate" => eval_run_summary(option(opts, :candidate_eval_run, nil)),
      "baseline" => baseline_eval_summary(assignment)
    }
    |> reject_empty()
  end

  defp eval_run_summary(%EvalRun{} = eval_run) do
    %{
      "eval_run_public_id" => eval_run.public_id,
      "suite_ref" => eval_run.suite_ref,
      "runner_version" => eval_run.runner_version,
      "status" => eval_run.status,
      "conclusion" => eval_run.conclusion,
      "required_case_count" => eval_run.required_case_count,
      "passed_case_count" => eval_run.passed_case_count,
      "failed_case_count" => eval_run.failed_case_count,
      "blocked_case_count" => eval_run.blocked_case_count
    }
  end

  defp eval_run_summary(_eval_run), do: nil

  defp baseline_eval_summary(%Assignment{metadata: metadata}) when is_map(metadata) do
    metadata
    |> Map.get("eval_gate", %{})
    |> safe_metadata_pick(~w(
      eval_run_public_id
      gate_decision_public_id
      suite_ref
      gate_status
      gate_decision
      reason_codes
    ))
  end

  defp baseline_eval_summary(_assignment), do: nil

  defp safe_metadata_pick(%{} = metadata, keys) do
    metadata
    |> Map.take(keys)
    |> reject_empty()
    |> case do
      empty when empty == %{} -> nil
      safe_metadata -> safe_metadata
    end
  end

  defp safe_metadata_pick(_metadata, _keys), do: nil

  defp retrieval_policy(%WorkflowVersion{} = version) do
    version.context_memory_policy
    |> normalized_map()
    |> Map.get("retrieval", %{})
    |> normalized_map()
  end

  defp normalized_map(%{} = map) do
    Map.new(map, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalized_map(_value), do: %{}

  defp option(opts, key, default) when is_list(opts) do
    case List.keyfind(opts, key, 0) || List.keyfind(opts, to_string(key), 0) do
      {_key, value} -> value
      nil -> default
    end
  end

  defp option(%{} = opts, key, default),
    do: Map.get(opts, key, Map.get(opts, to_string(key), default))

  defp option(_opts, _key, default), do: default

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
