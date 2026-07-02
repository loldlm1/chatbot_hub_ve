defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GoldenTask do
  @moduledoc """
  App-managed golden task metadata for workflow eval suites.

  Golden tasks reference deterministic simulation scenarios and expected safe
  outcomes. They never contain operator-authored messages, prompt bodies, raw
  tool payloads, or provider data.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  @enforce_keys [
    :id,
    :suite_ref,
    :case_ref,
    :case_version,
    :scenario_id,
    :required,
    :category,
    :expected_result_status,
    :expected_terminal_status,
    :failure_labels
  ]
  defstruct [
    :id,
    :suite_ref,
    :case_ref,
    :case_version,
    :scenario_id,
    :required,
    :category,
    :expected_result_status,
    :expected_terminal_status,
    :expected_reason_code,
    :expected_selected_node_id,
    :expected_selected_edge_id,
    :failure_labels
  ]

  def new(attrs) when is_map(attrs) do
    task = struct!(__MODULE__, attrs)

    if safe?(task), do: {:ok, task}, else: {:error, :unsafe_golden_task}
  end

  def to_safe_map(%__MODULE__{} = task) do
    %{
      "id" => task.id,
      "suite_ref" => task.suite_ref,
      "case_ref" => task.case_ref,
      "case_version" => task.case_version,
      "scenario_id" => task.scenario_id,
      "required" => task.required,
      "category" => task.category,
      "expected_result_status" => task.expected_result_status,
      "expected_terminal_status" => task.expected_terminal_status,
      "expected_reason_code" => task.expected_reason_code,
      "expected_selected_node_id" => task.expected_selected_node_id,
      "expected_selected_edge_id" => task.expected_selected_edge_id,
      "failure_labels" => task.failure_labels
    }
    |> reject_empty()
  end

  defp safe?(%__MODULE__{} = task), do: ArtifactSafety.safe?(to_safe_map(task))

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
