defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompileError do
  @moduledoc """
  Safe error returned when a compiled workflow cannot become executable.

  Issues are machine-readable and intentionally avoid embedding raw workflow
  payload values.
  """

  defexception [:message, issues: []]

  @type t :: %__MODULE__{}

  def new(issues) when is_list(issues) do
    %__MODULE__{message: "compiled workflow is not executable", issues: issues}
  end
end
