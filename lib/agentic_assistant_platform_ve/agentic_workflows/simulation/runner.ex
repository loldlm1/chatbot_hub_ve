defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Runner do
  @moduledoc """
  Context-owned deterministic workflow simulation boundary.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompileError
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Projection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Scenario
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  @supported_workflows %{
    "planned_tool_answer" => :planned_tool_answer
  }

  def simulate(workflow, version, scenario_id, opts \\ [])

  def simulate(
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        scenario_id,
        opts
      )
      when is_binary(scenario_id) do
    with :ok <- ensure_version_valid(version),
         :ok <- ensure_version_matches_workflow(workflow, version),
         {:ok, compiled} <- Runtime.compile(version.compiled_workflow_json || %{}) do
      run_supported_workflow(workflow, version, compiled, scenario_id, opts)
    else
      {:error, %CompileError{} = error} ->
        {:error, Projection.safe_error(compile_reason(error))}

      {:error, reason} ->
        {:error, Projection.safe_error(reason)}
    end
  end

  def simulate(_workflow, _version, _scenario_id, _opts),
    do: {:error, Projection.safe_error(:not_found)}

  def list_scenarios(%Workflow{} = workflow, _opts \\ []) do
    Scenario.list(workflow.key)
  end

  def supported?(%CompiledWorkflow{} = compiled),
    do: Map.has_key?(@supported_workflows, compiled.workflow_key)

  defp run_supported_workflow(workflow, version, compiled, scenario_id, opts) do
    if supported?(compiled) do
      with {:ok, scenario} <- Scenario.fetch(compiled.workflow_key, scenario_id) do
        context =
          scenario
          |> Scenario.runtime_context(simulation_context_opts(workflow, opts))
          |> Map.new()

        case Runtime.run_planned_tool_answer_shadow(compiled, context) do
          {:ok, result} ->
            {:ok, Projection.from_runtime(workflow, version, compiled, scenario, :ok, result)}

          {:error, result} ->
            {:ok, Projection.from_runtime(workflow, version, compiled, scenario, :error, result)}
        end
      else
        {:error, reason} -> {:error, Projection.safe_error(reason)}
      end
    else
      {:ok, Projection.unsupported(workflow, version, compiled, scenario_id)}
    end
  end

  defp ensure_version_valid(%WorkflowVersion{validation_status: "valid"}), do: :ok
  defp ensure_version_valid(%WorkflowVersion{}), do: {:error, :invalid_version_status}

  defp ensure_version_matches_workflow(
         %Workflow{id: workflow_id},
         %WorkflowVersion{agentic_workflow_id: workflow_id}
       )
       when is_integer(workflow_id),
       do: :ok

  defp ensure_version_matches_workflow(_workflow, _version), do: {:error, :not_found}

  defp simulation_context_opts(%Workflow{} = workflow, opts) do
    opts = Keyword.new(opts)

    [
      scope_kind: workflow.owner_scope_type,
      allowed_tenant_count: Keyword.get(opts, :allowed_tenant_count),
      terminal_decision_required: Keyword.get(opts, :terminal_decision_required),
      final_answer_validation_status: Keyword.get(opts, :final_answer_validation_status)
    ]
  end

  defp compile_reason(%CompileError{issues: [%{code: code} | _issues]}) when is_binary(code),
    do: code

  defp compile_reason(%CompileError{}), do: :compile_failed
end
