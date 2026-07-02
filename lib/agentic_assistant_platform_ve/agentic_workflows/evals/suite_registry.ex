defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry do
  @moduledoc """
  Registry for Phase 66 app-managed deterministic workflow eval suites.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GoldenTask
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Suite

  @required_suite_ref "workflow_eval.planned_tool_answer.required_v1"
  @required_suite_version "required_v1"
  @runner "deterministic_shadow"
  @runner_version "phase_66"

  def required_suite_ref, do: @required_suite_ref
  def runner, do: @runner
  def runner_version, do: @runner_version

  def list(_opts \\ []) do
    [required_suite()]
  end

  def summaries(opts \\ []) do
    opts
    |> list()
    |> Enum.map(&Suite.summary/1)
  end

  def fetch(@required_suite_ref), do: {:ok, required_suite()}
  def fetch(_suite_ref), do: {:error, :unknown_eval_suite_ref}

  def known_suite_ref?(suite_ref) do
    match?({:ok, %Suite{}}, fetch(suite_ref))
  end

  def supported_runner?(@runner), do: true
  def supported_runner?(_runner), do: false

  defp required_suite do
    tasks =
      [
        task!("fast_answer", "happy_path", "respond",
          expected_selected_node_id: "respond_fast_path",
          failure_labels: ["fast_answer_route_failed"]
        ),
        task!("needs_clarification", "clarification", "respond",
          expected_selected_node_id: "needs_clarification",
          failure_labels: ["clarification_route_failed"]
        ),
        task!("tool_assessment_success", "tool_path", "respond",
          expected_selected_node_id: "execute_tools",
          failure_labels: ["tool_path_failed"]
        ),
        task!("unauthorized_tool_call", "blocked_tool", "failed_public_safe",
          expected_selected_edge_id: "edge.tools.failed",
          failure_labels: ["unauthorized_tool_not_blocked"]
        ),
        task!("capability_gap", "policy_gap", "respond",
          expected_selected_node_id: "final_answer",
          failure_labels: ["capability_gap_route_failed"]
        ),
        task!("schema_failure", "schema_failure", "failed_public_safe",
          expected_selected_edge_id: "edge.final.failed",
          failure_labels: ["schema_failure_not_safe"]
        )
      ]

    {:ok, suite} =
      Suite.new(%{
        ref: @required_suite_ref,
        version: @required_suite_version,
        runner: @runner,
        runner_version: @runner_version,
        tasks: tasks
      })

    suite
  end

  defp task!(id, category, terminal_status, opts) do
    attrs = %{
      id: id,
      suite_ref: @required_suite_ref,
      case_ref: "#{@required_suite_ref}.#{id}",
      case_version: @required_suite_version,
      scenario_id: id,
      required: Keyword.get(opts, :required, true),
      category: category,
      expected_result_status: "ok",
      expected_terminal_status: terminal_status,
      expected_reason_code: Keyword.get(opts, :expected_reason_code),
      expected_selected_node_id: Keyword.get(opts, :expected_selected_node_id),
      expected_selected_edge_id: Keyword.get(opts, :expected_selected_edge_id),
      failure_labels: Keyword.fetch!(opts, :failure_labels)
    }

    {:ok, task} = GoldenTask.new(attrs)
    task
  end
end
