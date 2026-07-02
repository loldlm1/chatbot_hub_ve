defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter do
  @moduledoc """
  Shadow adapter for the current `planned_tool_answer` graph.

  This adapter is intentionally deterministic. It is used by Phase 61 tests to
  prove compiled graph routing, limits, and trace metadata against the current
  workflow shape without making the new engine the live chat runtime.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Engine
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Node
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Authorizer

  @planner_output_keys ~w(
    turn_action
    evidence_gap
    capability_gap_category
    planner_stage_echo
    evidence_judgement
    query_revision
  )

  def run(%CompiledWorkflow{} = workflow, context \\ %{}) when is_map(context) do
    state =
      workflow
      |> State.from_compiled_workflow(workflow_state: value(context, :workflow_state, %{}))

    Engine.run(workflow, state, handlers(),
      context: Map.put(context, :compiled_workflow, workflow)
    )
  end

  def handlers do
    %{
      "assemble_context" => &assemble_context/3,
      "planner_initial" => &planner/3,
      "planner_review" => &planner/3,
      "planner_terminal" => &planner/3,
      "tool_orchestrator" => &tool_orchestrator/3,
      "execute_tools" => &execute_tools/3,
      "final_answer" => &final_answer/3
    }
  end

  defp assemble_context(%Node{} = node, %State{} = state, context) do
    output =
      value(context, :assemble_context_output, %{
        "safe_context_metadata" => %{"status" => "assembled"}
      })

    {:ok, State.put_operation_output(state, node.id, output)}
  end

  defp planner(%Node{} = node, %State{} = state, context) do
    decision = planner_decision(context, node.id)
    safe_decision = Map.take(decision, @planner_output_keys)

    state =
      state
      |> State.increment_llm_attempts()
      |> State.increment_planner_attempts()
      |> State.put_node_output(node.id, safe_decision)
      |> maybe_put_planner_validation(node.id, decision)

    {:ok, state, %{"safe_status" => "planner_decision"}}
  end

  defp tool_orchestrator(%Node{} = node, %State{} = state, context) do
    payload =
      context
      |> value(:tool_calls, %{})
      |> Map.get(node.id, default_tool_call_payload())

    {tool_calls, metadata} = authorize_tool_calls(node, context, payload)

    state =
      state
      |> State.increment_llm_attempts()
      |> State.put_tool_calls(node.id, tool_calls)

    {:ok, state, Map.merge(%{"safe_status" => "tool_selection"}, metadata)}
  end

  defp execute_tools(%Node{} = node, %State{} = state, context) do
    unless tools_authorized?(state) do
      {:error, :unauthorized_tool_call}
    else
      do_execute_tools(node, state, context)
    end
  end

  defp do_execute_tools(%Node{} = node, %State{} = state, context) do
    output =
      value(context, :execute_tools_output, %{
        "safe_tool_metadata" => %{"status" => "evidence_ready"},
        "tools_evidence" => %{"evidence_status" => "answer_ready"}
      })

    workflow_state =
      value(context, :workflow_state_after_tools, %{
        "terminal_decision_required" => false
      })

    state =
      state
      |> State.increment_tool_rounds()
      |> State.put_operation_output(node.id, output)
      |> State.put_workflow_state(workflow_state)

    {:ok, state, %{"safe_status" => "tools_executed"}}
  end

  defp final_answer(%Node{} = node, %State{} = state, context) do
    validation =
      value(context, :final_answer_validation, %{
        "status" => "strict_json_valid"
      })

    output =
      value(context, :final_answer_output, %{
        "answer_text" => "Shadow parity answer",
        "card_mode" => "none",
        "selected_products" => []
      })

    state =
      state
      |> State.increment_llm_attempts()
      |> State.put_node_output(node.id, output)
      |> State.put_validation_status(node.id, validation)

    {:ok, state, %{"safe_status" => "final_answer"}}
  end

  defp maybe_put_planner_validation(
         %State{} = state,
         node_id,
         %{"turn_action" => "answer_now"} = decision
       ) do
    State.put_validation_status(state, node_id, %{
      "simple_answer_safe" => Map.get(decision, "simple_answer_safe", true)
    })
  end

  defp maybe_put_planner_validation(%State{} = state, node_id, decision) when is_map(decision) do
    case Map.fetch(decision, "simple_answer_safe") do
      {:ok, value} ->
        State.put_validation_status(state, node_id, %{"simple_answer_safe" => value})

      :error ->
        state
    end
  end

  defp planner_decision(context, node_id) do
    decisions = value(context, :planner_decisions, %{})

    Map.get(decisions, node_id, %{
      "turn_action" => "final_answer",
      "evidence_gap" => "none",
      "capability_gap_category" => "none",
      "planner_stage_echo" => planner_stage(node_id),
      "evidence_judgement" => "not_applicable",
      "query_revision" => %{"reason" => "none"}
    })
  end

  defp planner_stage("planner_review"), do: "evidence_review"
  defp planner_stage("planner_terminal"), do: "terminal_decision"
  defp planner_stage(_node_id), do: "initial_plan"

  defp authorize_tool_calls(%Node{}, _context, %{"status" => "invalid"}) do
    tool_calls = %{
      "status" => "invalid",
      "tool_authorization_status" => "blocked",
      "blocked_reason" => "invalid_tool_selection"
    }

    {tool_calls, tool_calls}
  end

  defp authorize_tool_calls(%Node{} = node, context, payload) do
    workflow = value(context, :compiled_workflow, nil)
    raw_calls = raw_tool_calls(payload)

    case Authorizer.authorize(workflow, node, raw_calls,
           scope_kind: value(context, :scope_kind, "tenant")
         ) do
      {:ok, _authorized_calls, metadata} ->
        tool_calls =
          metadata
          |> Map.take(~w(
            argument_field_names
            argument_hashes
            approval_required
            side_effect_class
            tool_authorization_status
            tool_grant_ref
            tool_names
          ))
          |> Map.put("status", "valid")

        {tool_calls, metadata}

      {:error, _issue, metadata} ->
        tool_calls =
          metadata
          |> Map.take(~w(
            approval_required
            blocked_reason
            side_effect_class
            tool_authorization_status
            tool_grant_ref
            tool_names
          ))
          |> Map.put("status", "invalid")

        {tool_calls, metadata}
    end
  end

  defp raw_tool_calls(%{"calls" => calls}) when is_list(calls), do: calls
  defp raw_tool_calls(%{"tool_calls" => calls}) when is_list(calls), do: calls
  defp raw_tool_calls(calls) when is_list(calls), do: calls
  defp raw_tool_calls(_payload), do: default_tool_call_payload()["calls"]

  defp default_tool_call_payload do
    %{
      "status" => "valid",
      "calls" => [
        %{
          "tool" => "search_catalog",
          "arguments" => %{"query" => "shadow catalog query", "limit" => 1}
        }
      ]
    }
  end

  defp tools_authorized?(%State{} = state) do
    case State.path_value(state, "tool_orchestrator.tool_calls.tool_authorization_status") do
      {:ok, "authorized"} -> true
      _status -> false
    end
  end

  defp value(map, key, default) when is_map(map) do
    Map.get(map, key, Map.get(map, to_string(key), default))
  end

  defp value(_map, _key, default), do: default
end
