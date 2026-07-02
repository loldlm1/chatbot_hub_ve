defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace do
  @moduledoc """
  Bounded audit-safe runtime trace for workflow graph execution.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  @max_events 80
  @max_string_length 160
  @max_list_items 20
  @max_projection_items @max_list_items
  @allowed_keys MapSet.new(~w(
    agent_ref
    agent_type
    approval_required
    argument_field_names
    argument_hash
    argument_hashes
    blocked_reason
    compiled_hash
    compaction_policy
    condition_result
    condition_results
    context_policy_ref
    edge_id
    error_code
    event
    event_count
    graph_hash
    loop_counts
    manifest_projection_ref
    memory_policy_ref
    memory_read_mode
    memory_write_executable
    memory_write_mode
    node_id
    node_kind
    omitted_memory_layer_reasons
    organization_scope_mode
    allowed_tenant_count
    prompt_content_visibility
    recent_messages_policy
    retrieval_mode
    retrieval_policy_ref
    retrieval_policy_status
    retrieval_scope_mode
    retrieval_top_k
    safe_status
    schema_ref
    selected_edge_ids
    selected_memory_layers
    selected_node_ids
    side_effect_class
    terminal_status
    terminal_node_id
    tool_authorization_status
    tool_grant_ref
    tool_name
    tool_names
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

  def workflow_metadata(%__MODULE__{} = trace, attrs \\ %{}) do
    attrs = attrs_map(attrs)
    compiled_workflow = attr(attrs, :compiled_workflow)
    workflow = attr(attrs, :workflow)
    workflow_version = attr(attrs, :workflow_version)

    source_manifest =
      first_present([
        attr(attrs, :source_manifest),
        field(compiled_workflow, :source_manifest),
        field(workflow_version, :source_manifest)
      ]) || %{}

    metadata =
      %{
        "workflow_key" =>
          first_present([
            attr(attrs, :workflow_key),
            field(compiled_workflow, :workflow_key),
            field(workflow, :key),
            latest_event_value(trace, "workflow_key")
          ]),
        "workflow_version_public_id" =>
          first_present([
            attr(attrs, :workflow_version_public_id),
            field(workflow_version, :public_id)
          ]),
        "graph_hash" =>
          first_present([
            attr(attrs, :graph_hash),
            field(source_manifest, :graph_hash),
            field(workflow_version, :graph_hash)
          ]),
        "compiled_hash" =>
          first_present([
            attr(attrs, :compiled_hash),
            field(source_manifest, :compiled_hash),
            field(workflow_version, :compiled_hash)
          ]),
        "selected_node_ids" => selected_node_ids(trace),
        "selected_edge_ids" => selected_edge_ids(trace),
        "condition_results" => condition_results(trace),
        "loop_counts" => latest_event_value(trace, "loop_counts"),
        "terminal_status" => latest_event_value(trace, "terminal_status"),
        "terminal_node_id" => latest_terminal_node_id(trace),
        "event_count" => length(trace.events)
      }
      |> reject_empty()
      |> project_event()

    if ArtifactSafety.safe?(metadata),
      do: metadata,
      else: %{"event_count" => length(trace.events)}
  end

  def put_workflow_metadata(metadata, %__MODULE__{} = trace, attrs \\ %{})
      when is_map(metadata) do
    Map.put(metadata, "agentic_workflow_runtime", workflow_metadata(trace, attrs))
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

  defp selected_node_ids(%__MODULE__{} = trace) do
    trace.events
    |> Enum.filter(&(&1["event"] == "node_enter"))
    |> Enum.map(& &1["node_id"])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(@max_projection_items)
  end

  defp selected_edge_ids(%__MODULE__{} = trace) do
    trace.events
    |> Enum.filter(&(&1["event"] == "edge_selected"))
    |> Enum.map(& &1["edge_id"])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(@max_projection_items)
  end

  defp condition_results(%__MODULE__{} = trace) do
    trace.events
    |> Enum.filter(&Map.has_key?(&1, "condition_result"))
    |> Enum.map(fn event ->
      %{
        "edge_id" => event["edge_id"],
        "result" => event["condition_result"]
      }
      |> reject_empty()
    end)
    |> Enum.take(@max_projection_items)
  end

  defp latest_terminal_node_id(%__MODULE__{} = trace) do
    trace.events
    |> Enum.reverse()
    |> Enum.find_value(fn
      %{"event" => "terminal", "node_id" => node_id} -> node_id
      _event -> nil
    end)
  end

  defp latest_event_value(%__MODULE__{} = trace, key) do
    trace.events
    |> Enum.reverse()
    |> Enum.find_value(fn event -> Map.get(event, key) end)
  end

  defp attrs_map(attrs) when is_list(attrs), do: Map.new(attrs)
  defp attrs_map(%{} = attrs), do: attrs
  defp attrs_map(_attrs), do: %{}

  defp attr(%{} = attrs, key) when is_atom(key) do
    Map.get(attrs, key) || Map.get(attrs, Atom.to_string(key))
  end

  defp attr(_attrs, _key), do: nil

  defp field(%{} = map, key) when is_atom(key) do
    Map.get(map, key) || Map.get(map, Atom.to_string(key))
  end

  defp field(_map, _key), do: nil

  defp first_present(values) do
    Enum.find(values, fn
      nil -> false
      "" -> false
      [] -> false
      value when is_map(value) -> map_size(value) > 0
      _value -> true
    end)
  end

  defp reject_empty(map) do
    map
    |> Enum.reject(fn
      {_key, nil} -> true
      {_key, ""} -> true
      {_key, []} -> true
      {_key, value} when is_map(value) -> map_size(value) == 0
      _entry -> false
    end)
    |> Map.new()
  end
end
