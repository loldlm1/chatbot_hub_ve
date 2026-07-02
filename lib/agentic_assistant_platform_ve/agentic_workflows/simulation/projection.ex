defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Projection do
  @moduledoc """
  Converts deterministic runtime results into browser-safe simulation maps.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.BudgetEstimate
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Scenario
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowProjection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  @max_steps 80
  @max_items 40
  @safe_error_message "Simulation is unavailable for this workflow version."

  def from_runtime(
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        %CompiledWorkflow{} = compiled,
        %{} = scenario,
        status,
        result
      )
      when status in [:ok, :error] do
    trace = result_trace(result)
    state = result_state(result)

    workflow_metadata =
      Trace.workflow_metadata(trace, workflow_metadata_attrs(workflow, version, compiled))

    events = Trace.events(trace)
    selected_node_ids = Map.get(workflow_metadata, "selected_node_ids", [])
    selected_edge_ids = Map.get(workflow_metadata, "selected_edge_ids", [])
    condition_results = Map.get(workflow_metadata, "condition_results", [])

    projection =
      %{
        result_status: result_status(status),
        reason_code: reason_code(status, result),
        workflow: workflow_summary(workflow, version, compiled),
        scenario: Scenario.project(scenario),
        terminal: terminal_summary(status, result, workflow_metadata),
        overlay:
          graph_overlay(
            version,
            selected_node_ids,
            selected_edge_ids,
            condition_results
          ),
        selected_node_ids: selected_node_ids,
        selected_edge_ids: selected_edge_ids,
        condition_results: condition_results,
        replay_metadata: workflow_metadata,
        loop_counts: loop_counts(state, workflow_metadata),
        compact_loop: compact_loop(state, compiled),
        expanded_steps: expanded_steps(events),
        trace: %{
          event_count: length(events),
          events: events
        },
        policy_decisions: policy_decisions(events),
        tool_authorization: tool_authorization(events),
        budget_estimate: BudgetEstimate.estimate(compiled, result, trace),
        warnings: warnings(status, result)
      }
      |> reject_empty()

    safe_projection(projection)
  end

  def unsupported(
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        %CompiledWorkflow{} = compiled,
        scenario_id
      ) do
    projection =
      %{
        result_status: "unsupported",
        reason_code: "unsupported_simulation_handler",
        workflow: workflow_summary(workflow, version, compiled),
        scenario: %{
          id: safe_string(scenario_id),
          workflow_key: safe_string(compiled.workflow_key)
        },
        terminal: %{status: "not_run", node_id: nil},
        overlay: graph_overlay(version, [], [], []),
        selected_node_ids: [],
        selected_edge_ids: [],
        condition_results: [],
        loop_counts: %{},
        compact_loop: compact_loop(nil, compiled),
        expanded_steps: [],
        trace: %{event_count: 0, events: []},
        policy_decisions: [],
        tool_authorization: [],
        budget_estimate: BudgetEstimate.estimate(compiled, %{}, Trace.new()),
        warnings: [
          %{
            code: "unsupported_simulation_handler",
            message: @safe_error_message
          }
        ]
      }
      |> reject_empty()

    safe_projection(projection)
  end

  def safe_error(reason) do
    %{
      result_status: "failed",
      reason_code: safe_reason_code(reason),
      message: @safe_error_message
    }
  end

  def audit_metadata(%{} = projection) do
    metadata =
      %{
        result_status: projection[:result_status],
        reason_code: projection[:reason_code],
        workflow_key: get_in(projection, [:workflow, :key]),
        workflow_public_id: get_in(projection, [:workflow, :public_id]),
        workflow_version_public_id: get_in(projection, [:workflow, :version_public_id]),
        scenario_id: get_in(projection, [:scenario, :id]),
        terminal_status: get_in(projection, [:terminal, :status]),
        terminal_node_id: get_in(projection, [:terminal, :node_id]),
        selected_node_count: length(List.wrap(projection[:selected_node_ids])),
        selected_edge_count: length(List.wrap(projection[:selected_edge_ids])),
        trace_event_count: get_in(projection, [:trace, :event_count]),
        budget_label: get_in(projection, [:budget_estimate, :label]),
        budget_approximate: get_in(projection, [:budget_estimate, :approximate?])
      }
      |> reject_empty()

    if ArtifactSafety.safe?(metadata), do: metadata, else: %{result_status: "failed"}
  end

  defp graph_overlay(version, selected_node_ids, selected_edge_ids, condition_results) do
    base_projection = WorkflowProjection.from_version(version)
    selected_nodes = MapSet.new(selected_node_ids)
    selected_edges = MapSet.new(selected_edge_ids)
    condition_index = condition_index(condition_results)

    %{
      nodes:
        base_projection.nodes
        |> Enum.map(fn node ->
          %{
            id: node.id,
            label: node.label,
            kind: node.kind,
            agent_ref: node.agent_ref,
            operation_type: node.operation_type,
            terminal_type: node.terminal_type,
            selected?: MapSet.member?(selected_nodes, node.id)
          }
          |> reject_empty()
        end)
        |> Enum.take(@max_items),
      edges:
        base_projection.edges
        |> Enum.map(fn edge ->
          condition_result = Map.get(condition_index, edge.id)

          %{
            id: edge.id,
            from: edge.from,
            to: edge.to,
            condition: edge.condition,
            selected?: MapSet.member?(selected_edges, edge.id),
            evaluated?: not is_nil(condition_result),
            condition_result: condition_result
          }
          |> reject_empty()
        end)
        |> Enum.take(@max_items)
    }
  end

  defp workflow_summary(
         %Workflow{} = workflow,
         %WorkflowVersion{} = version,
         %CompiledWorkflow{} = compiled
       ) do
    %{
      key: safe_string(workflow.key),
      public_id: safe_string(workflow.public_id),
      owner_scope_type: safe_string(workflow.owner_scope_type),
      version_public_id: safe_string(version.public_id),
      version_number: version.version_number,
      validation_status: safe_string(version.validation_status),
      compiled_workflow_key: safe_string(compiled.workflow_key),
      graph_hash: safe_string(version.graph_hash || compiled.source_manifest["graph_hash"]),
      compiled_hash:
        safe_string(version.compiled_hash || compiled.source_manifest["compiled_hash"])
    }
    |> reject_empty()
  end

  defp terminal_summary(status, result, workflow_metadata) do
    %{
      status: workflow_metadata["terminal_status"] || terminal_status(result),
      node_id: workflow_metadata["terminal_node_id"] || terminal_node_id(result),
      safe_status: if(status == :error, do: "failed", else: "ok")
    }
    |> reject_empty()
  end

  defp terminal_status(%{state: %State{} = state}), do: state.terminal_status
  defp terminal_status(_result), do: nil

  defp terminal_node_id(%{terminal_node_id: node_id}), do: node_id
  defp terminal_node_id(%{state: %State{} = state}), do: state.terminal_node_id
  defp terminal_node_id(_result), do: nil

  defp loop_counts(%State{} = state, _workflow_metadata), do: State.safe_metadata(state)
  defp loop_counts(_state, workflow_metadata), do: Map.get(workflow_metadata, "loop_counts", %{})

  defp compact_loop(%State{} = state, %CompiledWorkflow{} = compiled) do
    [
      loop_row(
        "llm_attempts",
        "LLM attempts",
        state.llm_attempts_used,
        compiled.hard_limits["max_llm_attempts_per_turn"]
      ),
      loop_row(
        "tool_rounds",
        "Tool rounds",
        state.tool_rounds_used,
        compiled.hard_limits["max_tool_rounds"]
      ),
      loop_row(
        "planner_attempts",
        "Planner attempts",
        state.planner_attempts_used,
        compiled.hard_limits["max_planner_attempts"]
      )
    ]
  end

  defp compact_loop(_state, %CompiledWorkflow{} = compiled) do
    [
      loop_row(
        "llm_attempts",
        "LLM attempts",
        0,
        compiled.hard_limits["max_llm_attempts_per_turn"]
      ),
      loop_row("tool_rounds", "Tool rounds", 0, compiled.hard_limits["max_tool_rounds"]),
      loop_row(
        "planner_attempts",
        "Planner attempts",
        0,
        compiled.hard_limits["max_planner_attempts"]
      )
    ]
  end

  defp loop_row(id, label, used, max) do
    %{id: id, label: label, used: used || 0, max: max || "unknown"}
  end

  defp expanded_steps(events) do
    events
    |> Enum.take(@max_steps)
    |> Enum.with_index(1)
    |> Enum.map(fn {event, index} ->
      event
      |> Map.take(~w(
        event
        node_id
        node_kind
        agent_ref
        agent_type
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
        argument_hashes
        argument_field_names
      ))
      |> Map.put("step_index", index)
    end)
  end

  defp policy_decisions(events) do
    events
    |> Enum.filter(fn event ->
      Enum.any?(
        ~w(context_policy_ref retrieval_policy_ref memory_policy_ref manifest_projection_ref retrieval_policy_status),
        &Map.has_key?(event, &1)
      )
    end)
    |> Enum.map(fn event ->
      Map.take(event, ~w(
        event
        node_id
        context_policy_ref
        memory_policy_ref
        manifest_projection_ref
        retrieval_policy_ref
        retrieval_policy_status
        retrieval_scope_mode
        retrieval_mode
        retrieval_top_k
        organization_scope_mode
        allowed_tenant_count
        memory_read_mode
        memory_write_mode
        memory_write_executable
        recent_messages_policy
        compaction_policy
        prompt_content_visibility
      ))
    end)
    |> Enum.take(@max_items)
  end

  defp tool_authorization(events) do
    events
    |> Enum.filter(&Map.has_key?(&1, "tool_authorization_status"))
    |> Enum.map(fn event ->
      Map.take(event, ~w(
        event
        node_id
        tool_grant_ref
        side_effect_class
        approval_required
        tool_authorization_status
        blocked_reason
        tool_names
        argument_hashes
        argument_field_names
        retrieval_policy_ref
        retrieval_policy_status
      ))
    end)
    |> Enum.take(@max_items)
  end

  defp condition_index(condition_results) do
    Map.new(condition_results, fn
      %{"edge_id" => edge_id, "result" => result} -> {edge_id, result}
      %{edge_id: edge_id, result: result} -> {edge_id, result}
      _entry -> {nil, nil}
    end)
    |> Map.delete(nil)
  end

  defp result_trace(%{trace: %Trace{} = trace}), do: trace
  defp result_trace(_result), do: Trace.new()

  defp result_state(%{state: %State{} = state}), do: state
  defp result_state(_result), do: nil

  defp result_status(:ok), do: "ok"
  defp result_status(:error), do: "failed"

  defp reason_code(:ok, _result), do: nil

  defp reason_code(:error, %{reason: %{code: code}}) when is_binary(code),
    do: safe_reason_code(code)

  defp reason_code(:error, reason), do: safe_reason_code(reason)

  defp warnings(:ok, _result), do: []

  defp warnings(:error, result),
    do: [%{code: reason_code(:error, result), message: @safe_error_message}]

  defp workflow_metadata_attrs(workflow, version, compiled) do
    %{
      workflow: workflow,
      workflow_version: version,
      compiled_workflow: compiled,
      workflow_key: compiled.workflow_key,
      workflow_version_public_id: version.public_id
    }
  end

  defp safe_projection(projection) do
    if ArtifactSafety.safe?(projection),
      do: projection,
      else: safe_error(:unsafe_simulation_projection)
  end

  defp safe_reason_code(reason) when is_atom(reason), do: Atom.to_string(reason)

  defp safe_reason_code(reason) when is_binary(reason) do
    reason
    |> String.replace(~r/[^a-zA-Z0-9_.-]/, "_")
    |> String.slice(0, 120)
  end

  defp safe_reason_code(%{code: code}), do: safe_reason_code(code)
  defp safe_reason_code(_reason), do: "simulation_failed"

  defp safe_string(nil), do: nil

  defp safe_string(value) when is_binary(value) do
    value
    |> String.replace(~r/[\r\n\t]+/, " ")
    |> String.slice(0, 160)
  end

  defp safe_string(value) when is_atom(value), do: safe_string(Atom.to_string(value))
  defp safe_string(value) when is_integer(value), do: Integer.to_string(value)
  defp safe_string(value), do: value |> inspect(limit: 10, printable_limit: 120) |> safe_string()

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
