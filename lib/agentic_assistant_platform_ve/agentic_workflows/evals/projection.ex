defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Projection do
  @moduledoc """
  Browser-safe projections for workflow eval and activation gate state.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecision

  @default_suite_ref "workflow_eval.planned_tool_answer.required_v1"

  def gate_summary(eval_run, gate_decision, opts \\ []) do
    summary =
      %{
        "status" => gate_status(gate_decision),
        "decision" => gate_decision(gate_decision),
        "suite_ref" => suite_ref(eval_run, gate_decision, opts),
        "eval_run_public_id" => public_id(eval_run),
        "gate_decision_public_id" => public_id(gate_decision),
        "gate_policy_ref" => field(gate_decision, :gate_policy_ref),
        "gate_mode" => field(gate_decision, :gate_mode),
        "required_case_count" => field(eval_run, :required_case_count) || 0,
        "passed_case_count" => field(eval_run, :passed_case_count) || 0,
        "failed_case_count" => field(eval_run, :failed_case_count) || 0,
        "blocked_case_count" => field(eval_run, :blocked_case_count) || 0,
        "reason_codes" => reason_codes(gate_decision),
        "stale" => stale?(gate_decision),
        "baseline" => baseline_summary(gate_decision),
        "eval_completed_at" => iso8601(field(eval_run, :completed_at)),
        "decided_at" => iso8601(field(gate_decision, :decided_at))
      }
      |> reject_empty()

    summary = Map.put(summary, "activation_allowed", gate_passed?(summary))

    if ArtifactSafety.safe?(summary) do
      summary
    else
      missing_summary("unsafe_gate_projection")
    end
  end

  def gate_passed?(%{"decision" => decision, "status" => status, "stale" => stale})
      when decision in ["passed", "rollback_allowed"] and status == "evaluated" and
             stale in [false, nil],
      do: true

  def gate_passed?(_summary), do: false

  defp gate_status(%GateDecision{status: status}) when is_binary(status), do: status
  defp gate_status(_gate_decision), do: "missing"

  defp gate_decision(%GateDecision{decision: decision}) when is_binary(decision), do: decision
  defp gate_decision(_gate_decision), do: "missing_eval"

  defp suite_ref(%EvalRun{suite_ref: suite_ref}, _gate_decision, _opts) when is_binary(suite_ref),
    do: suite_ref

  defp suite_ref(
         _eval_run,
         %GateDecision{metadata: %{"policy" => %{"suite_ref" => suite_ref}}},
         _opts
       )
       when is_binary(suite_ref),
       do: suite_ref

  defp suite_ref(_eval_run, _gate_decision, opts),
    do: option(opts, :suite_ref, @default_suite_ref)

  defp reason_codes(%GateDecision{reason_codes: reason_codes}) when is_list(reason_codes),
    do: reason_codes

  defp reason_codes(_gate_decision), do: ["gate_decision_missing"]

  defp stale?(%GateDecision{stale: stale}), do: stale == true
  defp stale?(_gate_decision), do: false

  defp baseline_summary(%GateDecision{metadata: %{"comparison" => %{} = comparison}}) do
    comparison
    |> Map.take(~w(
      mode
      baseline_assignment_public_id
      baseline_version_public_id
      candidate_version_public_id
    ))
    |> reject_empty()
  end

  defp baseline_summary(_gate_decision), do: %{"mode" => "unknown"}

  defp field(%EvalRun{} = record, field), do: Map.get(record, field)
  defp field(%GateDecision{} = record, field), do: Map.get(record, field)
  defp field(_record, _field), do: nil

  defp public_id(%{public_id: public_id}) when is_binary(public_id), do: public_id
  defp public_id(_record), do: nil

  defp iso8601(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)
  defp iso8601(_datetime), do: nil

  defp missing_summary(reason_code) do
    %{
      "status" => "missing",
      "decision" => "missing_eval",
      "suite_ref" => @default_suite_ref,
      "required_case_count" => 0,
      "passed_case_count" => 0,
      "failed_case_count" => 0,
      "blocked_case_count" => 0,
      "reason_codes" => [reason_code],
      "stale" => false,
      "baseline" => %{"mode" => "unknown"}
    }
  end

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
