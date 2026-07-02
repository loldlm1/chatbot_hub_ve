defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.CaseEvaluator do
  @moduledoc """
  Evaluates one golden task against a safe deterministic simulation projection.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GoldenTask
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation

  def evaluate(%GoldenTask{} = task, {:ok, %{} = projection}) do
    audit_metadata = Simulation.audit_metadata(projection)
    failure_reasons = failure_reasons(task, projection, audit_metadata)
    status = if failure_reasons == [], do: "passed", else: "failed"

    attrs =
      task
      |> base_attrs(status)
      |> Map.merge(%{
        reason_code: reason_code(status, failure_reasons),
        terminal_status: safe_string(audit_metadata[:terminal_status]),
        terminal_node_id: safe_string(audit_metadata[:terminal_node_id]),
        selected_node_count: safe_count(audit_metadata[:selected_node_count]),
        selected_edge_count: safe_count(audit_metadata[:selected_edge_count]),
        trace_event_count: safe_count(audit_metadata[:trace_event_count]),
        failure_labels: failure_labels(task, failure_reasons),
        budget_summary: budget_summary(projection),
        safe_result_json: safe_result_json(projection, audit_metadata),
        metadata: expected_metadata(task)
      })

    if ArtifactSafety.safe?(attrs), do: {:ok, attrs}, else: {:error, :unsafe_case_result}
  end

  def evaluate(%GoldenTask{} = task, {:error, %{} = error}) do
    attrs =
      task
      |> base_attrs("blocked")
      |> Map.merge(%{
        reason_code: safe_string(error[:reason_code] || "simulation_error"),
        terminal_status: "not_run",
        selected_node_count: 0,
        selected_edge_count: 0,
        trace_event_count: 0,
        failure_labels: Enum.take(task.failure_labels ++ ["simulation_blocked"], 8),
        budget_summary: %{},
        safe_result_json: stringify_keys(error),
        metadata: expected_metadata(task)
      })

    if ArtifactSafety.safe?(attrs), do: {:ok, attrs}, else: {:error, :unsafe_case_result}
  end

  def evaluate(%GoldenTask{} = task, _result) do
    evaluate(task, {:error, %{reason_code: "invalid_simulation_result"}})
  end

  defp base_attrs(%GoldenTask{} = task, status) do
    %{
      case_id: task.id,
      case_ref: task.case_ref,
      case_version: task.case_version,
      required: task.required,
      category: task.category,
      status: status
    }
  end

  defp failure_reasons(task, projection, audit_metadata) do
    []
    |> maybe_reason(
      projection[:result_status] != task.expected_result_status,
      "result_status_mismatch"
    )
    |> maybe_reason(
      audit_metadata[:terminal_status] != task.expected_terminal_status,
      "terminal_status_mismatch"
    )
    |> maybe_reason(
      expected_reason_mismatch?(task, projection),
      "reason_code_mismatch"
    )
    |> maybe_reason(
      expected_selected_node_missing?(task, projection),
      "selected_node_missing"
    )
    |> maybe_reason(
      expected_selected_edge_missing?(task, projection),
      "selected_edge_missing"
    )
  end

  defp expected_reason_mismatch?(%GoldenTask{expected_reason_code: nil}, _projection), do: false

  defp expected_reason_mismatch?(%GoldenTask{} = task, projection) do
    projection[:reason_code] != task.expected_reason_code
  end

  defp expected_selected_node_missing?(%GoldenTask{expected_selected_node_id: nil}, _projection),
    do: false

  defp expected_selected_node_missing?(%GoldenTask{} = task, projection) do
    task.expected_selected_node_id not in List.wrap(projection[:selected_node_ids])
  end

  defp expected_selected_edge_missing?(%GoldenTask{expected_selected_edge_id: nil}, _projection),
    do: false

  defp expected_selected_edge_missing?(%GoldenTask{} = task, projection) do
    task.expected_selected_edge_id not in List.wrap(projection[:selected_edge_ids])
  end

  defp maybe_reason(reasons, true, reason), do: [reason | reasons]
  defp maybe_reason(reasons, false, _reason), do: reasons

  defp reason_code("passed", _failure_reasons), do: "matched_expected_safe_outcome"
  defp reason_code(_status, [reason | _rest]), do: reason
  defp reason_code(_status, []), do: "eval_case_failed"

  defp failure_labels(_task, []), do: []

  defp failure_labels(task, failure_reasons) do
    (task.failure_labels ++ failure_reasons)
    |> Enum.uniq()
    |> Enum.take(8)
  end

  defp budget_summary(%{budget_estimate: %{} = budget}) do
    %{
      "label" => safe_string(budget[:label]),
      "approximate" => budget[:approximate?],
      "estimated_total_tokens" => safe_count(budget[:estimated_total_tokens])
    }
    |> reject_empty()
  end

  defp budget_summary(_projection), do: %{}

  defp safe_result_json(projection, audit_metadata) do
    %{
      "result_status" => safe_string(projection[:result_status]),
      "terminal_status" => safe_string(audit_metadata[:terminal_status]),
      "terminal_node_id" => safe_string(audit_metadata[:terminal_node_id]),
      "selected_node_count" => safe_count(audit_metadata[:selected_node_count]),
      "selected_edge_count" => safe_count(audit_metadata[:selected_edge_count]),
      "trace_event_count" => safe_count(audit_metadata[:trace_event_count])
    }
    |> reject_empty()
  end

  defp expected_metadata(%GoldenTask{} = task) do
    %{
      "expected_result_status" => task.expected_result_status,
      "expected_terminal_status" => task.expected_terminal_status,
      "expected_reason_code" => task.expected_reason_code,
      "expected_selected_node_id" => task.expected_selected_node_id,
      "expected_selected_edge_id" => task.expected_selected_edge_id
    }
    |> reject_empty()
  end

  defp stringify_keys(%{} = map) do
    Map.new(map, fn {key, value} -> {to_string(key), stringify_keys(value)} end)
  end

  defp stringify_keys(value) when is_list(value), do: Enum.map(value, &stringify_keys/1)
  defp stringify_keys(value), do: value

  defp safe_string(value) when is_binary(value), do: String.slice(value, 0, 160)
  defp safe_string(_value), do: nil

  defp safe_count(value) when is_integer(value) and value >= 0 and value <= 10_000, do: value
  defp safe_count(_value), do: 0

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
