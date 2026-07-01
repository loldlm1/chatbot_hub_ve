defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime do
  @moduledoc """
  Explicit non-default entrypoint for executable workflow runtime experiments.

  Phase 61 keeps this out of the live chat path. Production chat continues to
  use `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` until a later
  migration phase changes that boundary.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter

  def compile(compiled_workflow_json), do: Compiler.compile(compiled_workflow_json)

  def load_active(runtime_scope, surface, environment, opts \\ []),
    do: Loader.load_active(runtime_scope, surface, environment, opts)

  def run_planned_tool_answer_shadow(%CompiledWorkflow{} = workflow, opts \\ []) do
    PlannedToolAnswerAdapter.run(workflow, Map.new(opts))
  end
end
