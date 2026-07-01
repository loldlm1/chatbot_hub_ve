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

  def evaluate(nil, _state), do: {:ok, true}

  def evaluate(%__MODULE__{kind: :all, conditions: conditions}, state) do
    Enum.reduce_while(conditions, {:ok, true}, fn condition, {:ok, true} ->
      case evaluate(condition, state) do
        {:ok, true} -> {:cont, {:ok, true}}
        {:ok, false} -> {:halt, {:ok, false}}
        {:error, _issue} = error -> {:halt, error}
      end
    end)
  end

  def evaluate(%__MODULE__{kind: :any, conditions: conditions}, state) do
    Enum.reduce_while(conditions, {:ok, false}, fn condition, {:ok, false} ->
      case evaluate(condition, state) do
        {:ok, true} -> {:halt, {:ok, true}}
        {:ok, false} -> {:cont, {:ok, false}}
        {:error, _issue} = error -> {:halt, error}
      end
    end)
  end

  def evaluate(%__MODULE__{kind: :predicate, path: path, op: op, value: expected}, state) do
    case AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State.path_value(state, path) do
      {:ok, actual} -> compare(op, actual, expected, path)
      {:error, _reason} -> {:error, issue("unknown_predicate_path", path)}
    end
  end

  defp compare("exists", actual, _expected, _path), do: {:ok, not is_nil(actual)}
  defp compare("eq", actual, expected, _path), do: {:ok, actual == expected}
  defp compare("neq", actual, expected, _path), do: {:ok, actual != expected}

  defp compare("in", actual, expected, _path) when is_list(expected),
    do: {:ok, actual in expected}

  defp compare("not_in", actual, expected, _path) when is_list(expected),
    do: {:ok, actual not in expected}

  defp compare(op, actual, expected, path) when op in ["gt", "gte", "lt", "lte"] do
    if is_number(actual) and is_number(expected) do
      {:ok, numeric_compare(op, actual, expected)}
    else
      {:error, issue("invalid_predicate_value", path)}
    end
  end

  defp compare(_op, _actual, _expected, path), do: {:error, issue("invalid_edge_predicate", path)}

  defp numeric_compare("gt", actual, expected), do: actual > expected
  defp numeric_compare("gte", actual, expected), do: actual >= expected
  defp numeric_compare("lt", actual, expected), do: actual < expected
  defp numeric_compare("lte", actual, expected), do: actual <= expected

  defp issue(code, path) do
    AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator.issue(code, path)
  end
end
