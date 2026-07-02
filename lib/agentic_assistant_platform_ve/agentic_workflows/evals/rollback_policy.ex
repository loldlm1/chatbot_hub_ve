defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.RollbackPolicy do
  @moduledoc """
  Evaluates safe prior-known-good metadata for Phase 66 rollback activation.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GatePolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  @known_good_decisions ~w(passed rollback_allowed)
  @known_good_status "evaluated"
  @rollback_reason "prior_known_good_rollback"

  def known_good?(
        %Assignment{} = assignment,
        %WorkflowVersion{} = version,
        %GatePolicy{} = policy
      ) do
    gate = gate_metadata(assignment)

    assignment.agentic_workflow_version_id == version.id and
      ArtifactSafety.safe?(assignment.metadata || %{}) and
      gate["gate_status"] == @known_good_status and
      gate["gate_decision"] in @known_good_decisions and
      gate["suite_ref"] == policy.suite_ref and
      safe_reason_codes?(gate["reason_codes"])
  end

  def known_good?(_assignment, _version, _policy), do: false

  def decision_attrs(%GatePolicy{} = policy, %Assignment{} = prior_assignment, opts \\ []) do
    %{
      gate_policy_ref: policy.ref,
      gate_mode: policy.gate_mode,
      status: @known_good_status,
      decision: "rollback_allowed",
      stale: false,
      reason_codes: [@rollback_reason],
      agentic_workflow_eval_run_id: option(opts, :agentic_workflow_eval_run_id, nil),
      metadata: %{
        "source" => "phase_66_rollback_policy",
        "policy" => GatePolicy.to_safe_map(policy),
        "prior_assignment_public_id" => prior_assignment.public_id,
        "eval_gate" => safe_gate_metadata(prior_assignment)
      }
    }
  end

  def eval_run_public_id(%Assignment{} = assignment) do
    assignment
    |> gate_metadata()
    |> Map.get("eval_run_public_id")
  end

  defp safe_gate_metadata(%Assignment{} = assignment) do
    assignment
    |> gate_metadata()
    |> Map.take(~w(
      eval_run_public_id
      gate_decision_public_id
      suite_ref
      gate_status
      gate_decision
      reason_codes
    ))
    |> reject_empty()
  end

  defp gate_metadata(%Assignment{metadata: metadata}) when is_map(metadata) do
    case Map.get(metadata, "eval_gate") do
      %{} = gate -> gate
      _other -> %{}
    end
  end

  defp gate_metadata(_assignment), do: %{}

  defp safe_reason_codes?(reason_codes) when is_list(reason_codes) do
    Enum.all?(reason_codes, fn
      value when is_binary(value) ->
        String.match?(value, ~r/^[a-z][a-z0-9_.-]*$/) and String.length(value) <= 160

      _value ->
        false
    end)
  end

  defp safe_reason_codes?(_reason_codes), do: false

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
