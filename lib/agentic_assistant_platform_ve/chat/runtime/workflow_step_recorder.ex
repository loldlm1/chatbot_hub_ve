defmodule AgenticAssistantPlatformVe.Chat.Runtime.WorkflowStepRecorder do
  @moduledoc """
  Runtime wrapper for tenant-scoped workflow-step audit rows.
  """

  alias AgenticAssistantPlatformVe.Chat.WorkflowStepStore

  def start(scope, attrs, stage, metadata),
    do: WorkflowStepStore.start(scope, attrs, stage, metadata)

  def complete(scope, step, status, attempt, metadata),
    do: WorkflowStepStore.complete(scope, step, status, attempt, metadata)

  def fail(scope, step, error, attempt),
    do: WorkflowStepStore.fail(scope, step, error, attempt)
end
