defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader do
  @moduledoc """
  Optional assignment-based loader for executable workflow runtime experiments.

  This loader is intentionally not wired into the live chat runtime. It resolves
  immutable active workflow versions through the existing assignment context,
  then compiles the assigned JSON at the explicit Phase 61 runtime boundary.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompileError
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope

  @type loaded_workflow :: %{
          required(:assignment) => Assignment.t(),
          required(:workflow) => Workflow.t(),
          required(:workflow_version) => WorkflowVersion.t(),
          required(:compiled_workflow) => CompiledWorkflow.t()
        }

  @doc """
  Resolves and compiles the active workflow version for a trusted runtime scope.

  `surface`, `environment`, and optional `:rollout_scope` are passed to the
  existing assignment resolver so tenant and organization ownership checks stay
  centralized in `AgenticWorkflows`.
  """
  @spec load_active(RuntimeScope.t(), String.t(), String.t(), keyword() | map()) ::
          {:ok, loaded_workflow()} | {:error, atom() | CompileError.t()}
  def load_active(runtime_scope, surface, environment, opts \\ [])

  def load_active(%RuntimeScope{} = runtime_scope, surface, environment, opts) do
    with {:ok, %Assignment{} = assignment} <-
           AgenticWorkflows.resolve_active_version(runtime_scope, surface, environment, opts),
         {:ok, %WorkflowVersion{} = version} <- valid_version(assignment.workflow_version),
         {:ok, %CompiledWorkflow{} = compiled_workflow} <-
           Compiler.compile(version.compiled_workflow_json),
         :ok <- ensure_workflow_key_matches(assignment.workflow, compiled_workflow) do
      {:ok,
       %{
         assignment: assignment,
         workflow: assignment.workflow,
         workflow_version: version,
         compiled_workflow: compiled_workflow
       }}
    else
      {:error, reason} -> {:error, normalize_error(reason)}
    end
  end

  def load_active(_runtime_scope, _surface, _environment, _opts), do: {:error, :invalid_scope}

  defp valid_version(%WorkflowVersion{validation_status: "valid"} = version), do: {:ok, version}
  defp valid_version(%WorkflowVersion{}), do: {:error, :invalid_version_status}
  defp valid_version(_version), do: {:error, :not_found}

  defp ensure_workflow_key_matches(
         %Workflow{key: workflow_key},
         %CompiledWorkflow{workflow_key: workflow_key}
       ),
       do: :ok

  defp ensure_workflow_key_matches(%Workflow{}, %CompiledWorkflow{}),
    do: {:error, :workflow_key_mismatch}

  defp ensure_workflow_key_matches(_workflow, _compiled_workflow), do: {:error, :not_found}

  defp normalize_error(%CompileError{} = error), do: error
  defp normalize_error(:invalid_version_status), do: :invalid_version

  defp normalize_error(reason)
       when reason in [:not_found, :workflow_inactive, :assistant_inactive, :owner_inactive],
       do: :not_found

  defp normalize_error(reason) when reason in [:invalid_scope, :unsupported_surface], do: reason
  defp normalize_error(_reason), do: :invalid_runtime_assignment
end
