defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace do
  @moduledoc """
  Bounded audit-safe runtime trace for workflow graph execution.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  @max_events 80
  @max_string_length 160
  @max_list_items 20
  @allowed_keys MapSet.new(~w(
    agent_ref
    agent_type
    condition_result
    edge_id
    error_code
    event
    loop_counts
    node_id
    node_kind
    safe_status
    schema_ref
    terminal_status
    tool_grant_ref
    workflow_key
    workflow_version_public_id
  ))

  defstruct events: [], max_events: @max_events

  def new(opts \\ []) do
    %__MODULE__{max_events: Keyword.get(opts, :max_events, @max_events)}
  end

  def add(%__MODULE__{} = trace, event, attrs \\ %{}) when is_binary(event) do
    safe_event =
      attrs
      |> Map.put("event", event)
      |> project_event()

    %{trace | events: Enum.take(trace.events ++ [safe_event], -trace.max_events)}
  end

  def events(%__MODULE__{} = trace), do: trace.events

  def metadata(%__MODULE__{} = trace) do
    %{
      "event_count" => length(trace.events),
      "events" => trace.events
    }
  end

  defp project_event(attrs) do
    attrs
    |> Enum.reduce(%{}, fn {key, value}, event ->
      key = to_string(key)

      if MapSet.member?(@allowed_keys, key) and ArtifactSafety.safe?(%{key => value}) do
        Map.put(event, key, bound_value(value))
      else
        event
      end
    end)
  end

  defp bound_value(value) when is_binary(value), do: String.slice(value, 0, @max_string_length)
  defp bound_value(value) when is_number(value) or is_boolean(value) or is_nil(value), do: value

  defp bound_value(value) when is_list(value) do
    value
    |> Enum.take(@max_list_items)
    |> Enum.map(&bound_value/1)
  end

  defp bound_value(value) when is_map(value) do
    value
    |> Enum.take(@max_list_items)
    |> Map.new(fn {key, nested_value} -> {to_string(key), bound_value(nested_value)} end)
  end

  defp bound_value(_value), do: nil
end
