defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Replay do
  @moduledoc """
  Safe trace metadata replay for workflow simulation.

  Replay overlays bounded metadata onto a selected immutable workflow version.
  It never calls providers, tools, retrieval, memory, jobs, or the shadow
  runtime.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Projection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowProjection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  @max_map_keys 40
  @max_list_items 80
  @max_string_length 180
  @max_depth 5
  @allowed_keys MapSet.new(~w(
    compiled_hash
    condition_results
    event_count
    events
    graph_hash
    loop_counts
    selected_edge_ids
    selected_node_ids
    terminal_node_id
    terminal_status
    workflow_key
    workflow_version_public_id
  ))
  @allowed_event_keys MapSet.new(~w(
    agent_ref
    agent_type
    allowed_tenant_count
    blocked_reason
    condition_result
    context_policy_ref
    edge_id
    error_code
    event
    loop_counts
    node_id
    node_kind
    retrieval_policy_ref
    safe_status
    schema_ref
    terminal_node_id
    terminal_status
    tool_authorization_status
    tool_grant_ref
    tool_names
    workflow_key
  ))

  def replay(
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        metadata,
        _opts \\ []
      ) do
    with {:ok, metadata} <- normalize_metadata(metadata),
         :ok <- ensure_version_match(version, metadata) do
      {:ok, project_replay(workflow, version, metadata)}
    else
      {:error, reason} -> {:error, Projection.safe_error(reason)}
    end
  end

  def historical_metadata(_workflow, _version, _opts \\ []) do
    {:error, Projection.safe_error(:historical_trace_unavailable)}
  end

  defp normalize_metadata(%{"agentic_workflow_runtime" => metadata}) when is_map(metadata),
    do: normalize_metadata(metadata)

  defp normalize_metadata(%{agentic_workflow_runtime: metadata}) when is_map(metadata),
    do: normalize_metadata(metadata)

  defp normalize_metadata(metadata) when is_map(metadata) do
    metadata = stringify_keys(metadata)

    with :ok <- ensure_allowed_keys(metadata),
         :ok <- ensure_bounded(metadata),
         :ok <- ensure_safe(metadata) do
      {:ok,
       metadata
       |> Map.take(MapSet.to_list(@allowed_keys))
       |> sanitize_events()
       |> derive_from_events()
       |> reject_empty()}
    end
  end

  defp normalize_metadata(_metadata), do: {:error, :invalid_replay_metadata}

  defp ensure_version_match(%WorkflowVersion{} = version, metadata) do
    case Map.get(metadata, "workflow_version_public_id") do
      nil -> :ok
      public_id when public_id == version.public_id -> :ok
      _other -> {:error, :workflow_version_mismatch}
    end
  end

  defp project_replay(%Workflow{} = workflow, %WorkflowVersion{} = version, metadata) do
    base_projection = WorkflowProjection.from_version(version)
    selected_node_ids = safe_string_list(metadata["selected_node_ids"])
    selected_edge_ids = safe_string_list(metadata["selected_edge_ids"])
    condition_results = safe_condition_results(metadata["condition_results"])
    node_ids = MapSet.new(Enum.map(base_projection.nodes, & &1.id))
    edge_ids = MapSet.new(Enum.map(base_projection.edges, & &1.id))
    missing_node_ids = Enum.reject(selected_node_ids, &MapSet.member?(node_ids, &1))
    missing_edge_ids = Enum.reject(selected_edge_ids, &MapSet.member?(edge_ids, &1))

    projection =
      %{
        result_status: "replayed",
        reason_code: nil,
        workflow: workflow_summary(workflow, version, metadata),
        replay: %{
          status: "available",
          warnings: replay_warnings(version, metadata, missing_node_ids, missing_edge_ids)
        },
        terminal: %{
          status: metadata["terminal_status"],
          node_id: metadata["terminal_node_id"],
          safe_status: "replayed"
        },
        selected_node_ids: selected_node_ids,
        selected_edge_ids: selected_edge_ids,
        condition_results: condition_results,
        loop_counts: safe_map(metadata["loop_counts"]),
        overlay:
          graph_overlay(
            base_projection,
            selected_node_ids,
            selected_edge_ids,
            condition_results,
            missing_node_ids,
            missing_edge_ids
          ),
        step_audit: step_audit(metadata),
        trace: %{
          event_count: metadata["event_count"] || length(List.wrap(metadata["events"])),
          events: Map.get(metadata, "events", [])
        },
        warnings: replay_warnings(version, metadata, missing_node_ids, missing_edge_ids)
      }
      |> reject_empty()

    if ArtifactSafety.safe?(projection),
      do: projection,
      else: Projection.safe_error(:unsafe_replay_projection)
  end

  defp workflow_summary(%Workflow{} = workflow, %WorkflowVersion{} = version, metadata) do
    %{
      key: safe_string(workflow.key),
      public_id: safe_string(workflow.public_id),
      owner_scope_type: safe_string(workflow.owner_scope_type),
      version_public_id: safe_string(version.public_id),
      version_number: version.version_number,
      validation_status: safe_string(version.validation_status),
      graph_hash: safe_string(metadata["graph_hash"] || version.graph_hash),
      compiled_hash: safe_string(metadata["compiled_hash"] || version.compiled_hash)
    }
    |> reject_empty()
  end

  defp graph_overlay(
         base_projection,
         selected_node_ids,
         selected_edge_ids,
         condition_results,
         missing_node_ids,
         missing_edge_ids
       ) do
    selected_nodes = MapSet.new(selected_node_ids)
    selected_edges = MapSet.new(selected_edge_ids)
    condition_index = Map.new(condition_results, &{&1["edge_id"], &1["result"]})

    %{
      nodes:
        base_projection.nodes
        |> Enum.map(fn node ->
          %{
            id: node.id,
            label: node.label,
            kind: node.kind,
            replayed?: MapSet.member?(selected_nodes, node.id)
          }
          |> reject_empty()
        end)
        |> Kernel.++(
          Enum.map(missing_node_ids, fn node_id ->
            %{
              id: node_id,
              replayed?: true,
              missing?: true,
              status: "unavailable_in_selected_version"
            }
          end)
        ),
      edges:
        base_projection.edges
        |> Enum.map(fn edge ->
          condition_result = Map.get(condition_index, edge.id)

          %{
            id: edge.id,
            from: edge.from,
            to: edge.to,
            condition: edge.condition,
            replayed?: MapSet.member?(selected_edges, edge.id),
            evaluated?: not is_nil(condition_result),
            condition_result: condition_result
          }
          |> reject_empty()
        end)
        |> Kernel.++(
          Enum.map(missing_edge_ids, fn edge_id ->
            %{
              id: edge_id,
              replayed?: true,
              missing?: true,
              status: "unavailable_in_selected_version"
            }
          end)
        )
    }
  end

  defp step_audit(%{"events" => events}) when is_list(events) and events != [] do
    events
    |> Enum.take(@max_list_items)
    |> Enum.with_index(1)
    |> Enum.map(fn {event, index} ->
      event
      |> Map.take(~w(
        event
        node_id
        node_kind
        agent_ref
        agent_type
        schema_ref
        edge_id
        condition_result
        terminal_status
        terminal_node_id
        loop_counts
        safe_status
        error_code
        context_policy_ref
        retrieval_policy_ref
        tool_grant_ref
        tool_authorization_status
        blocked_reason
        tool_names
      ))
      |> Map.put("step_index", index)
    end)
  end

  defp step_audit(metadata) do
    node_steps =
      metadata
      |> Map.get("selected_node_ids", [])
      |> Enum.map(&%{"event" => "replayed_node", "node_id" => &1})

    edge_steps =
      metadata
      |> Map.get("selected_edge_ids", [])
      |> Enum.map(&%{"event" => "replayed_edge", "edge_id" => &1})

    (node_steps ++ edge_steps)
    |> Enum.take(@max_list_items)
    |> Enum.with_index(1)
    |> Enum.map(fn {step, index} -> Map.put(step, "step_index", index) end)
  end

  defp replay_warnings(version, metadata, missing_node_ids, missing_edge_ids) do
    []
    |> maybe_warning(
      hash_mismatch?(version.graph_hash, metadata["graph_hash"]),
      "graph_hash_mismatch"
    )
    |> maybe_warning(
      hash_mismatch?(version.compiled_hash, metadata["compiled_hash"]),
      "compiled_hash_mismatch"
    )
    |> maybe_warning(missing_node_ids != [], "missing_replayed_nodes")
    |> maybe_warning(missing_edge_ids != [], "missing_replayed_edges")
  end

  defp maybe_warning(warnings, true, code), do: [%{code: code, safe_status: "warning"} | warnings]
  defp maybe_warning(warnings, false, _code), do: warnings

  defp hash_mismatch?(_current, nil), do: false
  defp hash_mismatch?(nil, _replayed), do: false
  defp hash_mismatch?(current, replayed), do: current != replayed

  defp ensure_allowed_keys(metadata) do
    if Enum.all?(Map.keys(metadata), &MapSet.member?(@allowed_keys, &1)) do
      :ok
    else
      {:error, :unsupported_replay_metadata}
    end
  end

  defp ensure_bounded(metadata) do
    if bounded?(metadata, 0), do: :ok, else: {:error, :oversized_replay_metadata}
  end

  defp ensure_safe(metadata) do
    if ArtifactSafety.safe?(metadata), do: :ok, else: {:error, :unsafe_replay_metadata}
  end

  defp sanitize_events(%{"events" => events} = metadata) when is_list(events) do
    events =
      events
      |> Enum.take(@max_list_items)
      |> Enum.map(fn
        event when is_map(event) ->
          event
          |> stringify_keys()
          |> Map.take(MapSet.to_list(@allowed_event_keys))
          |> reject_empty()

        _event ->
          %{}
      end)
      |> Enum.reject(&(&1 == %{}))

    Map.put(metadata, "events", events)
  end

  defp sanitize_events(metadata), do: metadata

  defp derive_from_events(%{"events" => events} = metadata) when is_list(events) do
    metadata
    |> Map.put_new("event_count", length(events))
    |> Map.put_new("selected_node_ids", selected_node_ids(events))
    |> Map.put_new("selected_edge_ids", selected_edge_ids(events))
    |> Map.put_new("condition_results", condition_results(events))
    |> Map.put_new("loop_counts", latest_value(events, "loop_counts"))
    |> Map.put_new("terminal_status", latest_value(events, "terminal_status"))
    |> Map.put_new("terminal_node_id", latest_terminal_node_id(events))
  end

  defp derive_from_events(metadata), do: metadata

  defp selected_node_ids(events) do
    events
    |> Enum.filter(&(&1["event"] == "node_enter"))
    |> Enum.map(& &1["node_id"])
    |> safe_string_list()
  end

  defp selected_edge_ids(events) do
    events
    |> Enum.filter(&(&1["event"] == "edge_selected"))
    |> Enum.map(& &1["edge_id"])
    |> safe_string_list()
  end

  defp condition_results(events) do
    events
    |> Enum.filter(&Map.has_key?(&1, "condition_result"))
    |> Enum.map(fn event ->
      %{"edge_id" => event["edge_id"], "result" => event["condition_result"]}
      |> reject_empty()
    end)
    |> Enum.take(@max_list_items)
  end

  defp latest_terminal_node_id(events) do
    events
    |> Enum.reverse()
    |> Enum.find_value(fn
      %{"event" => "terminal", "node_id" => node_id} -> node_id
      _event -> nil
    end)
  end

  defp latest_value(events, key) do
    events
    |> Enum.reverse()
    |> Enum.find_value(&Map.get(&1, key))
  end

  defp safe_condition_results(values) when is_list(values) do
    values
    |> Enum.take(@max_list_items)
    |> Enum.map(fn
      %{"edge_id" => edge_id, "result" => result} ->
        %{"edge_id" => safe_string(edge_id), "result" => result}

      %{edge_id: edge_id, result: result} ->
        %{"edge_id" => safe_string(edge_id), "result" => result}

      _value ->
        %{}
    end)
    |> Enum.reject(&(&1 == %{}))
  end

  defp safe_condition_results(_values), do: []

  defp safe_string_list(values) when is_list(values) do
    values
    |> Enum.map(&safe_string/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(@max_list_items)
  end

  defp safe_string_list(_values), do: []

  defp safe_map(value) when is_map(value) do
    value
    |> stringify_keys()
    |> Enum.take(@max_map_keys)
    |> Map.new(fn {key, value} -> {key, safe_scalar(value)} end)
  end

  defp safe_map(_value), do: %{}

  defp safe_scalar(value) when is_binary(value), do: safe_string(value)
  defp safe_scalar(value) when is_number(value) or is_boolean(value) or is_nil(value), do: value
  defp safe_scalar(_value), do: nil

  defp bounded?(_value, depth) when depth > @max_depth, do: false

  defp bounded?(value, depth) when is_map(value) do
    map_size(value) <= @max_map_keys and
      Enum.all?(value, fn {key, nested} ->
        is_binary(to_string(key)) and String.length(to_string(key)) <= @max_string_length and
          bounded?(nested, depth + 1)
      end)
  end

  defp bounded?(value, depth) when is_list(value) do
    length(value) <= @max_list_items and Enum.all?(value, &bounded?(&1, depth + 1))
  end

  defp bounded?(value, _depth) when is_binary(value),
    do: String.length(value) <= @max_string_length

  defp bounded?(value, _depth) when is_number(value) or is_boolean(value) or is_nil(value),
    do: true

  defp bounded?(_value, _depth), do: false

  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn {key, value} ->
      value =
        cond do
          is_map(value) -> stringify_keys(value)
          is_list(value) -> Enum.map(value, &if(is_map(&1), do: stringify_keys(&1), else: &1))
          true -> value
        end

      {to_string(key), value}
    end)
  end

  defp safe_string(nil), do: nil

  defp safe_string(value) when is_binary(value) do
    value
    |> String.replace(~r/[\r\n\t]+/, " ")
    |> String.slice(0, @max_string_length)
  end

  defp safe_string(value) when is_atom(value), do: value |> Atom.to_string() |> safe_string()
  defp safe_string(value) when is_integer(value), do: Integer.to_string(value)
  defp safe_string(_value), do: nil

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
