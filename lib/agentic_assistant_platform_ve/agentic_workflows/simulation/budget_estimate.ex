defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.BudgetEstimate do
  @moduledoc """
  Approximate budget projection for deterministic workflow simulation.

  This module only reads already-compiled workflow metadata and selected-path
  counters. It never performs provider pricing lookups or rollout decisions.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace

  @unknown "unknown"

  def estimate(%CompiledWorkflow{} = workflow, result, trace) do
    state = result_state(result)
    event_count = trace_event_count(trace)

    estimate = %{
      label: "Approximate simulation budget",
      approximate?: true,
      pricing_lookup: "not_queried",
      gate_decision: "not_applicable",
      hard_limits: hard_limits(workflow),
      selected_path: selected_path(state, event_count),
      route_refs: route_refs(workflow),
      token_budget: safe_budget_map(first_present_budget(workflow, "token_budget")),
      cost_budget: safe_budget_map(first_present_budget(workflow, "cost_budget")),
      deadline_ms: integer_or_unknown(workflow.source_manifest["deadline_ms"]),
      notes: [
        "Uses compiled workflow limits and selected-path counters only.",
        "Does not authorize activation, rollout, or eval success."
      ]
    }

    if ArtifactSafety.safe?(estimate), do: estimate, else: unsafe_estimate()
  end

  def estimate(_workflow, _result, _trace), do: unsafe_estimate()

  defp hard_limits(%CompiledWorkflow{hard_limits: hard_limits}) when is_map(hard_limits) do
    %{
      max_llm_attempts_per_turn: integer_or_unknown(hard_limits["max_llm_attempts_per_turn"]),
      max_tool_rounds: integer_or_unknown(hard_limits["max_tool_rounds"]),
      default_tool_rounds: integer_or_unknown(hard_limits["default_tool_rounds"]),
      max_planner_attempts: integer_or_unknown(hard_limits["max_planner_attempts"])
    }
  end

  defp selected_path(%State{} = state, event_count) do
    %{
      llm_attempts_used: state.llm_attempts_used,
      tool_rounds_used: state.tool_rounds_used,
      planner_attempts_used: state.planner_attempts_used,
      event_count: event_count
    }
  end

  defp selected_path(_state, event_count) do
    %{
      llm_attempts_used: 0,
      tool_rounds_used: 0,
      planner_attempts_used: 0,
      event_count: event_count
    }
  end

  defp route_refs(%CompiledWorkflow{} = workflow) do
    %{
      agent_refs:
        workflow.nodes
        |> Enum.map(& &1.agent_ref)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
        |> Enum.take(20),
      tool_grant_refs:
        workflow.tool_grants
        |> Enum.map(& &1.id)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
        |> Enum.take(20)
    }
  end

  defp result_state(%{state: %State{} = state}), do: state
  defp result_state(_result), do: nil

  defp trace_event_count(%Trace{} = trace), do: length(Trace.events(trace))
  defp trace_event_count(_trace), do: 0

  defp first_present_budget(%CompiledWorkflow{} = workflow, key) do
    [
      get_in(workflow.source_manifest, [key]),
      get_in(workflow.audit_projection, [key]),
      get_in(workflow.context_policy, [key]),
      get_in(workflow.compiler, [key])
    ]
    |> Enum.find(fn
      nil -> false
      "" -> false
      value when is_map(value) -> map_size(value) > 0
      _value -> true
    end)
  end

  defp safe_budget_map(nil), do: %{"status" => @unknown}

  defp safe_budget_map(value) when is_map(value) do
    if ArtifactSafety.safe?(value) do
      value
      |> Enum.take(20)
      |> Map.new(fn {key, value} -> {to_string(key), safe_budget_value(value)} end)
    else
      %{"status" => @unknown}
    end
  end

  defp safe_budget_map(value) when is_binary(value), do: %{"status" => String.slice(value, 0, 80)}
  defp safe_budget_map(value) when is_number(value), do: %{"value" => value}
  defp safe_budget_map(_value), do: %{"status" => @unknown}

  defp safe_budget_value(value) when is_binary(value), do: String.slice(value, 0, 120)
  defp safe_budget_value(value) when is_number(value) or is_boolean(value), do: value

  defp safe_budget_value(value) when is_list(value),
    do: value |> Enum.take(10) |> Enum.map(&safe_budget_value/1)

  defp safe_budget_value(value) when is_map(value), do: safe_budget_map(value)
  defp safe_budget_value(_value), do: nil

  defp integer_or_unknown(value) when is_integer(value), do: value
  defp integer_or_unknown(_value), do: @unknown

  defp unsafe_estimate do
    %{
      label: "Approximate simulation budget",
      approximate?: true,
      pricing_lookup: "not_queried",
      gate_decision: "not_applicable",
      hard_limits: %{},
      selected_path: %{},
      route_refs: %{},
      token_budget: %{"status" => @unknown},
      cost_budget: %{"status" => @unknown}
    }
  end
end
