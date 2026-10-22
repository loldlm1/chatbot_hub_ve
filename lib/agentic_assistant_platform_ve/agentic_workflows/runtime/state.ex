defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State do
  @moduledoc """
  Server-owned runtime state for executable workflow graph decisions.

  The model may contribute validated node outputs. Counters, routing state,
  validation status, and terminal state remain owned by the runtime.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  defstruct node_outputs: %{},
            validation_statuses: %{},
            tool_calls: %{},
            workflow_state: %{},
            llm_attempts_used: 0,
            tool_rounds_used: 0,
            planner_attempts_used: 0,
            max_llm_attempts_per_turn: 0,
            max_tool_rounds: 0,
            max_planner_attempts: 0,
            terminal_status: "active",
            terminal_node_id: nil,
            metadata: %{}

  def new(opts \\ []) do
    opts = Map.new(opts)
    hard_limits = Map.get(opts, :hard_limits, %{})

    %__MODULE__{
      max_llm_attempts_per_turn: integer_limit(hard_limits, "max_llm_attempts_per_turn"),
      max_tool_rounds: integer_limit(hard_limits, "max_tool_rounds"),
      max_planner_attempts: integer_limit(hard_limits, "max_planner_attempts"),
      workflow_state: safe_map(Map.get(opts, :workflow_state, %{})),
      metadata: safe_map(Map.get(opts, :metadata, %{}))
    }
  end

  def from_compiled_workflow(%{hard_limits: hard_limits}, opts \\ []) do
    opts
    |> Map.new()
    |> Map.put(:hard_limits, hard_limits)
    |> new()
  end

  def put_node_output(%__MODULE__{} = state, node_id, output) when is_binary(node_id) do
    put_safe_map(state, :node_outputs, node_id, output)
  end

  def put_validation_status(%__MODULE__{} = state, node_id, status) when is_binary(node_id) do
    put_safe_map(state, :validation_statuses, node_id, status)
  end

  def put_tool_calls(%__MODULE__{} = state, node_id, tool_calls) when is_binary(node_id) do
    put_safe_map(state, :tool_calls, node_id, tool_calls)
  end

  def put_operation_output(%__MODULE__{} = state, node_id, output) when is_binary(node_id) do
    put_node_output(state, node_id, output)
  end

  def put_workflow_state(%__MODULE__{} = state, attrs) when is_map(attrs) do
    %{state | workflow_state: safe_map(attrs)}
  end

  def increment_llm_attempts(%__MODULE__{} = state, amount \\ 1),
    do: %{state | llm_attempts_used: state.llm_attempts_used + amount}

  def increment_tool_rounds(%__MODULE__{} = state, amount \\ 1),
    do: %{state | tool_rounds_used: state.tool_rounds_used + amount}

  def increment_planner_attempts(%__MODULE__{} = state, amount \\ 1),
    do: %{state | planner_attempts_used: state.planner_attempts_used + amount}

  def mark_terminal(%__MODULE__{} = state, node_id, status \\ "terminal") do
    %{state | terminal_node_id: node_id, terminal_status: status}
  end

  def within_limits?(%__MODULE__{} = state) do
    state.llm_attempts_used <= state.max_llm_attempts_per_turn and
      state.tool_rounds_used <= state.max_tool_rounds and
      state.planner_attempts_used <= state.max_planner_attempts
  end

  def limit_status(%__MODULE__{} = state) do
    cond do
      state.llm_attempts_used > state.max_llm_attempts_per_turn -> {:error, :llm_attempt_limit}
      state.tool_rounds_used > state.max_tool_rounds -> {:error, :tool_round_limit}
      state.planner_attempts_used > state.max_planner_attempts -> {:error, :planner_attempt_limit}
      true -> :ok
    end
  end

  def safe_metadata(%__MODULE__{} = state) do
    %{
      "llm_attempts_used" => state.llm_attempts_used,
      "tool_rounds_used" => state.tool_rounds_used,
      "planner_attempts_used" => state.planner_attempts_used,
      "terminal_status" => state.terminal_status,
      "terminal_node_id" => state.terminal_node_id
    }
  end

  def path_value(%__MODULE__{} = state, "workflow_state." <> field) do
    workflow_state_value(state, field)
  end

  def path_value(%__MODULE__{} = state, path) when is_binary(path) do
    with [node_id, section | field_parts] when field_parts != [] <- String.split(path, ".") do
      case section do
        "output" -> nested_value(Map.get(state.node_outputs, node_id), field_parts)
        "validation" -> nested_value(Map.get(state.validation_statuses, node_id), field_parts)
        "tool_calls" -> nested_value(Map.get(state.tool_calls, node_id), field_parts)
        _section -> {:error, :unknown_path}
      end
    else
      _invalid -> {:error, :unknown_path}
    end
  end

  def path_value(_state, _path), do: {:error, :unknown_path}

  defp workflow_state_value(%__MODULE__{} = state, field) do
    case Map.fetch(state.workflow_state, field) do
      {:ok, value} ->
        {:ok, value}

      :error ->
        computed_workflow_state_value(state, field)
    end
  end

  defp computed_workflow_state_value(%__MODULE__{} = state, "llm_attempts_used"),
    do: {:ok, state.llm_attempts_used}

  defp computed_workflow_state_value(%__MODULE__{} = state, "tool_rounds_used"),
    do: {:ok, state.tool_rounds_used}

  defp computed_workflow_state_value(%__MODULE__{} = state, "planner_attempts_used"),
    do: {:ok, state.planner_attempts_used}

  defp computed_workflow_state_value(%__MODULE__{} = state, "tool_rounds_remaining"),
    do: {:ok, max(state.max_tool_rounds - state.tool_rounds_used, 0)}

  defp computed_workflow_state_value(%__MODULE__{} = state, "planner_attempts_remaining"),
    do: {:ok, max(state.max_planner_attempts - state.planner_attempts_used, 0)}

  defp computed_workflow_state_value(%__MODULE__{} = state, "max_tool_rounds"),
    do: {:ok, state.max_tool_rounds}

  defp computed_workflow_state_value(%__MODULE__{} = state, "terminal_state"),
    do: {:ok, state.terminal_status}

  defp computed_workflow_state_value(_state, _field), do: {:error, :unknown_path}

  defp nested_value(nil, _field_parts), do: {:error, :unknown_path}

  defp nested_value(value, field_parts) do
    Enum.reduce_while(field_parts, value, fn field, current ->
      case current do
        %{} -> reduce_map_field(current, field)
        _value -> {:halt, {:error, :unknown_path}}
      end
    end)
    |> case do
      {:error, _reason} = error -> error
      value -> {:ok, value}
    end
  end

  defp reduce_map_field(map, field) do
    case Map.fetch(map, field) do
      {:ok, value} -> {:cont, value}
      :error -> {:halt, {:error, :unknown_path}}
    end
  end

  defp put_safe_map(%__MODULE__{} = state, field, key, value) when is_map(value) do
    if ArtifactSafety.safe?(value) do
      Map.update!(state, field, &Map.put(&1, key, safe_map(value)))
    else
      state
    end
  end

  defp put_safe_map(%__MODULE__{} = state, field, key, value) do
    if ArtifactSafety.safe?(value) do
      Map.update!(state, field, &Map.put(&1, key, value))
    else
      state
    end
  end

  defp safe_map(value) when is_map(value) do
    if ArtifactSafety.safe?(value), do: stringify_keys(value), else: %{}
  end

  defp safe_map(_value), do: %{}

  defp stringify_keys(map) do
    Map.new(map, fn {key, value} ->
      value =
        if is_map(value) do
          stringify_keys(value)
        else
          value
        end

      {to_string(key), value}
    end)
  end

  # The three callers supply literal server-owned hard-limit keys.
  # sobelow_skip ["DOS.StringToAtom"]
  defp integer_limit(map, key) when is_map(map) do
    case Map.get(map, key) || Map.get(map, String.to_atom(key)) do
      value when is_integer(value) -> value
      _value -> 0
    end
  rescue
    ArgumentError -> 0
  end

  defp integer_limit(_map, _key), do: 0
end
