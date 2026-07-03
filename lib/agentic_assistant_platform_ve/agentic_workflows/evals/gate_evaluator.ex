defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateEvaluator do
  @moduledoc """
  Evaluates latest compatible eval evidence for a workflow activation gate.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GatePolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  def evaluate(
        %GatePolicy{} = policy,
        %WorkflowVersion{} = version,
        eval_run,
        comparison,
        opts \\ []
      ) do
    surface = option(opts, :assistant_surface, nil)
    environment = option(opts, :environment, nil)
    rollout_scope = option(opts, :rollout_scope, nil)

    {decision, status, stale, reason_codes} =
      decision(policy, version, eval_run, surface, environment, rollout_scope)

    attrs = %{
      assistant_surface: surface,
      environment: environment,
      rollout_scope: rollout_scope,
      gate_policy_ref: policy.ref,
      gate_mode: policy.gate_mode,
      status: status,
      decision: decision,
      stale: stale,
      reason_codes: reason_codes,
      agentic_workflow_eval_run_id: eval_run_id(eval_run),
      eval_run_public_id: public_id(eval_run),
      metadata:
        metadata(policy, eval_run, comparison, %{
          "assistant_surface" => surface,
          "environment" => environment,
          "rollout_scope" => rollout_scope
        })
    }

    if ArtifactSafety.safe?(attrs), do: {:ok, attrs}, else: {:error, :unsafe_gate_decision}
  end

  def projection(attrs) when is_map(attrs) do
    %{
      "gate_policy_ref" => attrs[:gate_policy_ref],
      "gate_mode" => attrs[:gate_mode],
      "status" => attrs[:status],
      "decision" => attrs[:decision],
      "stale" => attrs[:stale],
      "reason_codes" => attrs[:reason_codes],
      "eval_run_public_id" => attrs[:eval_run_public_id],
      "metadata" => attrs[:metadata]
    }
    |> reject_empty()
  end

  defp decision(_policy, _version, nil, _surface, _environment, _rollout_scope) do
    {"missing_eval", "blocked", false, ["required_eval_missing"]}
  end

  defp decision(policy, version, %EvalRun{} = eval_run, surface, environment, rollout_scope) do
    cond do
      stale?(policy, version, eval_run, surface, environment, rollout_scope) ->
        {"stale_eval", "blocked", true, stale_reason_codes(policy, version, eval_run)}

      eval_run.conclusion == "passed" ->
        {"passed", "evaluated", false, ["required_eval_passed"]}

      eval_run.conclusion == "blocked" ->
        {"failed", "blocked", false, ["required_eval_blocked"]}

      true ->
        {"failed", "blocked", false, ["required_eval_failed"]}
    end
  end

  defp stale?(policy, version, eval_run, surface, environment, rollout_scope) do
    eval_run.suite_ref != policy.suite_ref or
      eval_run.suite_version != policy.suite_version or
      eval_run.runner != policy.runner or
      eval_run.runner_version != policy.runner_version or
      eval_run.agentic_workflow_version_id != version.id or
      eval_run.graph_hash != version.graph_hash or
      eval_run.sidecar_hash != version.sidecar_hash or
      eval_run.compiled_hash != version.compiled_hash or
      eval_run.assistant_surface != surface or
      eval_run.environment != environment or
      eval_run.rollout_scope != rollout_scope
  end

  defp stale_reason_codes(policy, version, eval_run) do
    []
    |> maybe_reason(eval_run.suite_ref != policy.suite_ref, "suite_ref_mismatch")
    |> maybe_reason(eval_run.suite_version != policy.suite_version, "suite_version_mismatch")
    |> maybe_reason(eval_run.runner != policy.runner, "runner_mismatch")
    |> maybe_reason(eval_run.runner_version != policy.runner_version, "runner_version_mismatch")
    |> maybe_reason(eval_run.agentic_workflow_version_id != version.id, "version_mismatch")
    |> maybe_reason(eval_run.graph_hash != version.graph_hash, "graph_hash_mismatch")
    |> maybe_reason(eval_run.sidecar_hash != version.sidecar_hash, "sidecar_hash_mismatch")
    |> maybe_reason(eval_run.compiled_hash != version.compiled_hash, "compiled_hash_mismatch")
    |> Enum.reverse()
    |> case do
      [] -> ["eval_scope_mismatch"]
      reasons -> reasons
    end
  end

  defp metadata(policy, eval_run, comparison, scope) do
    %{
      "source" => "phase_66_gate_evaluator",
      "policy" => GatePolicy.to_safe_map(policy),
      "eval_run_public_id" => public_id(eval_run),
      "eval_run_conclusion" => eval_run && eval_run.conclusion,
      "comparison" => comparison,
      "scope" => scope
    }
    |> reject_empty()
  end

  defp public_id(%{public_id: public_id}) when is_binary(public_id), do: public_id
  defp public_id(_record), do: nil

  defp eval_run_id(%EvalRun{id: id}) when is_integer(id), do: id
  defp eval_run_id(_eval_run), do: nil

  defp maybe_reason(reasons, true, reason), do: [reason | reasons]
  defp maybe_reason(reasons, false, _reason), do: reasons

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
