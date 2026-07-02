defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation do
  @moduledoc """
  Public facade for safe deterministic workflow simulation helpers.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Projection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Runner
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  def list_scenarios(%Workflow{} = workflow, opts \\ []),
    do: Runner.list_scenarios(workflow, opts)

  def simulate(%Workflow{} = workflow, %WorkflowVersion{} = version, scenario_id, opts \\ []),
    do: Runner.simulate(workflow, version, scenario_id, opts)

  def safe_error(reason), do: Projection.safe_error(reason)

  def audit_metadata(projection), do: Projection.audit_metadata(projection)
end
