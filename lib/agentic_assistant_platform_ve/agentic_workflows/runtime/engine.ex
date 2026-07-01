defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Engine do
  @moduledoc """
  Pure graph walker for executable workflow contracts.

  Node effects are injected through handlers. This keeps graph routing and
  limits testable without coupling the engine to chat, LLM, or tool adapters.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Condition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Edge
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Node
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace

  def run(%CompiledWorkflow{} = workflow, %State{} = state, handlers, opts \\ []) do
    trace = Keyword.get(opts, :trace, Trace.new())
    max_steps = Keyword.get(opts, :max_steps, 100)
    context = Keyword.get(opts, :context, %{})

    walk(workflow.start_node_id, workflow, state, trace, handlers, context, 0, max_steps)
  end

  defp walk(_node_id, _workflow, state, trace, _handlers, _context, steps, max_steps)
       when steps > max_steps do
    {:error, failure("step_limit_exceeded", state, trace)}
  end

  defp walk(node_id, workflow, state, trace, handlers, context, steps, max_steps) do
    with %Node{} = node <- Map.get(workflow.node_index, node_id),
         :ok <- State.limit_status(state) do
      trace = Trace.add(trace, "node_enter", node_metadata(workflow, node))

      if final_terminal?(workflow, node) do
        terminal_state = State.mark_terminal(state, node.id, node.terminal_type)

        trace =
          Trace.add(trace, "terminal", node_metadata(workflow, node, terminal_state))

        {:ok, %{state: terminal_state, trace: trace, terminal_node_id: node.id}}
      else
        case execute_node(node, state, handlers, context) do
          {:ok, next_state, result_metadata} ->
            trace =
              Trace.add(
                trace,
                "node_result",
                node_metadata(workflow, node, next_state)
                |> Map.merge(result_metadata)
              )

            with :ok <- State.limit_status(next_state),
                 {:ok, edge, trace} <- select_edge(workflow, node, next_state, trace) do
              walk(edge.to, workflow, next_state, trace, handlers, context, steps + 1, max_steps)
            else
              {:error, reason} when is_atom(reason) ->
                {:error, failure(to_string(reason), next_state, trace)}

              {:error, issue} ->
                {:error, failure(issue.code, next_state, trace)}
            end

          {:error, reason} ->
            {:error,
             failure(
               to_string(reason),
               state,
               Trace.add(trace, "node_failed", node_metadata(workflow, node))
             )}
        end
      end
    else
      {:error, reason} ->
        {:error, failure(to_string(reason), state, trace)}

      nil ->
        {:error, failure("unknown_node", state, trace)}
    end
  end

  defp execute_node(%Node{kind: "terminal"}, state, _handlers, _context), do: {:ok, state, %{}}

  defp execute_node(%Node{} = node, state, handlers, context) do
    handler = Map.get(handlers, node.id) || Map.get(handlers, node.kind)

    case handler do
      fun when is_function(fun, 3) ->
        case fun.(node, state, context) do
          {:ok, %State{} = next_state} ->
            {:ok, next_state, %{}}

          {:ok, %State{} = next_state, metadata} when is_map(metadata) ->
            {:ok, next_state, metadata}

          {:error, reason} ->
            {:error, reason}

          _other ->
            {:error, :invalid_node_handler_result}
        end

      _missing ->
        {:error, :missing_node_handler}
    end
  end

  defp select_edge(%CompiledWorkflow{} = workflow, %Node{} = node, %State{} = state, trace) do
    edges = Enum.filter(workflow.edges, &(&1.from == node.id))

    edges
    |> Enum.reduce_while({:ok, [], trace}, fn edge, {:ok, selected, trace} ->
      case evaluate_edge(edge, state) do
        {:ok, true} ->
          trace = Trace.add(trace, "edge_evaluated", edge_metadata(workflow, edge, true))
          {:cont, {:ok, selected ++ [edge], trace}}

        {:ok, false} ->
          trace = Trace.add(trace, "edge_evaluated", edge_metadata(workflow, edge, false))
          {:cont, {:ok, selected, trace}}

        {:error, issue} ->
          {:halt, {:error, issue}}
      end
    end)
    |> case do
      {:ok, [edge], trace} ->
        {:ok, edge, Trace.add(trace, "edge_selected", edge_metadata(workflow, edge, true))}

      {:ok, [], _trace} ->
        {:error, SchemaValidator.issue("missing_route", node.id)}

      {:ok, _edges, _trace} ->
        {:error, SchemaValidator.issue("ambiguous_route", node.id)}

      {:error, issue} ->
        {:error, issue}
    end
  end

  defp evaluate_edge(%Edge{condition: condition}, %State{} = state) do
    Condition.evaluate(condition, state)
  end

  defp final_terminal?(%CompiledWorkflow{} = workflow, %Node{} = node) do
    node.id in workflow.terminal_node_ids
  end

  defp node_metadata(workflow, node, state \\ nil) do
    %{
      "workflow_key" => workflow.workflow_key,
      "node_id" => node.id,
      "node_kind" => node.kind,
      "agent_ref" => node.agent_ref,
      "agent_type" => node.agent_type,
      "schema_ref" => node.schema_ref,
      "tool_grant_ref" => node.tool_grant_ref,
      "loop_counts" => loop_counts(state),
      "terminal_status" => state && state.terminal_status,
      "safe_status" => "ok"
    }
  end

  defp edge_metadata(workflow, edge, result) do
    %{
      "workflow_key" => workflow.workflow_key,
      "edge_id" => edge.id,
      "condition_result" => result,
      "safe_status" => "ok"
    }
  end

  defp loop_counts(nil), do: %{}

  defp loop_counts(%State{} = state) do
    %{
      "llm_attempts_used" => state.llm_attempts_used,
      "tool_rounds_used" => state.tool_rounds_used,
      "planner_attempts_used" => state.planner_attempts_used
    }
  end

  defp failure(code, state, trace) do
    %{
      reason: SchemaValidator.issue(code, "#"),
      state: state,
      trace: Trace.add(trace, "failed", %{"error_code" => code, "safe_status" => "failed"})
    }
  end
end
