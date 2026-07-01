defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Edge do
  @moduledoc """
  Runtime-safe workflow edge metadata.
  """

  @enforce_keys [:id, :from, :to]
  defstruct [:id, :from, :to, :condition]
end
