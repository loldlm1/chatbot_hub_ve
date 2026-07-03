defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Runner do
  @moduledoc """
  Runs Phase 66 deterministic workflow eval suites.

  The runner executes app-managed golden tasks through the deterministic shadow
  simulation boundary only. It does not call live providers, live tools, RAG,
  external HTTP, Oban jobs, approval handlers, or live chat runtime entrypoints.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.CaseEvaluator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.LiveProviderRunner
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Report
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Suite
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  def run(workflow, version, suite_ref, opts \\ [])

  def run(%Workflow{} = workflow, %WorkflowVersion{} = version, suite_ref, opts)
      when is_binary(suite_ref) do
    opts = Map.new(opts)

    with {:ok, %Suite{} = suite} <- SuiteRegistry.fetch(suite_ref),
         :ok <- ensure_runner_supported(suite),
         {:ok, eval_result} <- run_suite(workflow, version, suite, opts) do
      {:ok, eval_result}
    end
  end

  def run(_workflow, _version, _suite_ref, _opts), do: {:error, :not_found}

  defp ensure_runner_supported(%Suite{runner: runner}) do
    if SuiteRegistry.supported_runner?(runner), do: :ok, else: {:error, :unsupported_eval_runner}
  end

  defp run_suite(workflow, version, %Suite{runner: "deterministic_shadow"} = suite, opts) do
    with {:ok, case_results} <- run_cases(workflow, version, suite, opts),
         counts = counts(case_results),
         generated_at = DateTime.utc_now(:second),
         {:ok, report} <-
           Report.build(%{
             suite: suite,
             workflow: workflow,
             version: version,
             owner_attrs: Map.fetch!(opts, :owner_attrs),
             assistant_id: Map.fetch!(opts, :assistant_id),
             assistant_surface: Map.fetch!(opts, :assistant_surface),
             environment: Map.fetch!(opts, :environment),
             rollout_scope: Map.fetch!(opts, :rollout_scope),
             case_results: case_results,
             counts: counts,
             generated_at: generated_at
           }) do
      {:ok,
       %{
         suite: suite,
         case_result_attrs: case_results,
         eval_run_attrs: eval_run_attrs(suite, version, opts, counts, report, generated_at)
       }}
    end
  end

  defp run_suite(workflow, version, %Suite{runner: "live_provider_readiness"} = suite, opts) do
    LiveProviderRunner.run(workflow, version, suite, opts)
  end

  defp run_suite(_workflow, _version, %Suite{}, _opts), do: {:error, :unsupported_eval_runner}

  defp run_cases(workflow, version, suite, opts) do
    suite.tasks
    |> Enum.reduce_while({:ok, []}, fn task, {:ok, results} ->
      simulation_result =
        Simulation.simulate(
          workflow,
          version,
          task.scenario_id,
          simulation_opts(opts)
        )

      case CaseEvaluator.evaluate(task, simulation_result) do
        {:ok, attrs} -> {:cont, {:ok, [attrs | results]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, results} -> {:ok, Enum.reverse(results)}
      {:error, _reason} = error -> error
    end
  end

  defp simulation_opts(opts) do
    [
      allowed_tenant_count: Map.get(opts, :allowed_tenant_count),
      terminal_decision_required: Map.get(opts, :terminal_decision_required),
      final_answer_validation_status: Map.get(opts, :final_answer_validation_status)
    ]
  end

  defp counts(case_results) do
    %{
      required_case_count: Enum.count(case_results, & &1.required),
      optional_case_count: Enum.count(case_results, &(not &1.required)),
      passed_case_count: Enum.count(case_results, &(&1.status == "passed")),
      failed_case_count: Enum.count(case_results, &(&1.status == "failed")),
      blocked_case_count: Enum.count(case_results, &(&1.status == "blocked")),
      skipped_case_count: Enum.count(case_results, &(&1.status == "skipped"))
    }
  end

  defp eval_run_attrs(suite, version, opts, counts, report, generated_at) do
    counts
    |> Map.merge(%{
      assistant_surface: Map.fetch!(opts, :assistant_surface),
      environment: Map.fetch!(opts, :environment),
      rollout_scope: Map.fetch!(opts, :rollout_scope),
      suite_ref: suite.ref,
      suite_version: suite.version,
      runner: suite.runner,
      runner_version: suite.runner_version,
      status: "completed",
      conclusion: conclusion(counts),
      graph_hash: version.graph_hash,
      sidecar_hash: version.sidecar_hash,
      compiled_hash: version.compiled_hash,
      started_at: generated_at,
      completed_at: generated_at,
      generated_by_id: Map.get(opts, :generated_by_id),
      report_json: report,
      report_hash: Report.hash(report),
      metadata: %{
        "source" => "phase_66_deterministic_eval_runner",
        "suite_ref" => suite.ref,
        "runner" => suite.runner
      }
    })
  end

  defp conclusion(%{blocked_case_count: count}) when count > 0, do: "blocked"
  defp conclusion(%{failed_case_count: count}) when count > 0, do: "failed"
  defp conclusion(_counts), do: "passed"
end
