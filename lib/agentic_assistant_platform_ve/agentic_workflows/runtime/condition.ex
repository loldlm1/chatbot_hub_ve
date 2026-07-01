defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Condition do
  @moduledoc """
  Normalized runtime condition.

  Sprint 1 only stores compiled condition metadata. Sprint 2 owns condition
  evaluation.
  """

  @enforce_keys [:kind]
  defstruct [:kind, :path, :op, :value, conditions: []]

  def from_normalized(%{kind: kind, conditions: conditions}) when kind in [:all, :any] do
    %__MODULE__{kind: kind, conditions: Enum.map(conditions, &from_normalized/1)}
  end

  def from_normalized(%{kind: :predicate, path: path, op: op} = condition) do
    %__MODULE__{
      kind: :predicate,
      path: path,
      op: op,
      value: Map.get(condition, :value)
    }
  end
end
