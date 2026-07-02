defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Simulation.Scenario do
  @moduledoc """
  App-managed deterministic simulation scenarios.

  Scenario data is intentionally small, bounded, and free of raw customer
  messages or prompt bodies. Runtime context is only passed to the deterministic
  shadow adapter and is not returned from public simulation projections.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  @workflow_key "planned_tool_answer"
  @max_label_length 80
  @max_description_length 220
  @allowed_scope_kinds ~w(tenant organization)
  @allowed_validation_statuses ~w(strict_json_valid schema_failure_exhausted)

  @scenarios [
    %{
      id: "fast_answer",
      workflow_key: @workflow_key,
      label: "Fast answer",
      description: "Planner safely answers without tool assessment.",
      category: "happy_path",
      context: %{
        planner_decisions: %{
          "planner_initial" => %{
            "turn_action" => "answer_now",
            "simple_answer_safe" => true
          }
        }
      }
    },
    %{
      id: "needs_clarification",
      workflow_key: @workflow_key,
      label: "Needs clarification",
      description: "Planner routes to a safe clarification response.",
      category: "clarification",
      context: %{
        planner_decisions: %{
          "planner_initial" => %{"turn_action" => "needs_clarification"}
        }
      }
    },
    %{
      id: "tool_assessment_success",
      workflow_key: @workflow_key,
      label: "Tool assessment success",
      description: "Planner authorizes a read-only catalog tool path before final answer.",
      category: "tool_path",
      context: %{
        planner_decisions: %{
          "planner_initial" => %{"turn_action" => "tool_assessment"},
          "planner_review" => %{"turn_action" => "final_answer"}
        },
        tool_calls: %{
          "tool_orchestrator" => %{
            "status" => "valid",
            "calls" => [
              %{
                "tool" => "search_catalog",
                "arguments" => %{"query" => "simulation_catalog_lookup", "limit" => 1}
              }
            ]
          }
        },
        workflow_state_after_tools: %{"terminal_decision_required" => false}
      }
    },
    %{
      id: "unauthorized_tool_call",
      workflow_key: @workflow_key,
      label: "Unauthorized tool call",
      description: "Tool authorization blocks a tool outside the workflow grant.",
      category: "blocked_tool",
      context: %{
        planner_decisions: %{
          "planner_initial" => %{"turn_action" => "tool_assessment"}
        },
        tool_calls: %{
          "tool_orchestrator" => %{
            "status" => "valid",
            "calls" => [
              %{
                "tool" => "checkout",
                "arguments" => %{"operation" => "blocked_simulation_request"}
              }
            ]
          }
        }
      }
    },
    %{
      id: "capability_gap",
      workflow_key: @workflow_key,
      label: "Capability gap",
      description: "Planner identifies an unsupported commerce mutation and answers safely.",
      category: "policy_gap",
      context: %{
        planner_decisions: %{
          "planner_initial" => %{
            "turn_action" => "capability_gap",
            "capability_gap_category" => "mutable_commerce"
          }
        }
      }
    },
    %{
      id: "schema_failure",
      workflow_key: @workflow_key,
      label: "Schema failure",
      description: "Final answer validation exhausts the strict JSON retry path.",
      category: "schema_failure",
      context: %{
        planner_decisions: %{
          "planner_initial" => %{"turn_action" => "final_answer"}
        },
        final_answer_validation: %{"status" => "schema_failure_exhausted"}
      }
    }
  ]

  def list(workflow_key, opts \\ [])

  def list(workflow_key, _opts) when is_binary(workflow_key) do
    @scenarios
    |> Enum.filter(&(&1.workflow_key == workflow_key))
    |> Enum.map(&project/1)
  end

  def list(_workflow_key, _opts), do: []

  def fetch(workflow_key, scenario_id) when is_binary(workflow_key) and is_binary(scenario_id) do
    @scenarios
    |> Enum.find(&(&1.workflow_key == workflow_key and &1.id == scenario_id))
    |> case do
      nil -> {:error, :unknown_simulation_scenario}
      scenario -> {:ok, scenario}
    end
  end

  def fetch(_workflow_key, _scenario_id), do: {:error, :unknown_simulation_scenario}

  def project(%{} = scenario) do
    %{
      id: bounded_string(scenario.id, @max_label_length),
      workflow_key: bounded_string(scenario.workflow_key, @max_label_length),
      label: bounded_string(scenario.label, @max_label_length),
      description: bounded_string(scenario.description, @max_description_length),
      category: bounded_string(scenario.category, @max_label_length)
    }
  end

  def runtime_context(%{} = scenario, opts \\ []) do
    opts = Map.new(opts)

    scenario.context
    |> Map.merge(scope_context(opts))
    |> apply_structured_overrides(opts)
    |> ensure_safe_context()
  end

  defp scope_context(opts) do
    %{}
    |> maybe_put(:scope_kind, normalized_scope_kind(Map.get(opts, :scope_kind)))
    |> maybe_put(:allowed_tenant_count, bounded_count(Map.get(opts, :allowed_tenant_count)))
  end

  defp apply_structured_overrides(context, opts) do
    context
    |> put_terminal_decision_override(Map.get(opts, :terminal_decision_required))
    |> put_final_validation_override(Map.get(opts, :final_answer_validation_status))
  end

  defp put_terminal_decision_override(context, value) when is_boolean(value) do
    Map.put(context, :workflow_state_after_tools, %{"terminal_decision_required" => value})
  end

  defp put_terminal_decision_override(context, _value), do: context

  defp put_final_validation_override(context, value) when value in @allowed_validation_statuses do
    Map.put(context, :final_answer_validation, %{"status" => value})
  end

  defp put_final_validation_override(context, _value), do: context

  defp normalized_scope_kind(value) when is_binary(value) and value in @allowed_scope_kinds,
    do: value

  defp normalized_scope_kind(_value), do: nil

  defp bounded_count(value) when is_integer(value) and value >= 0 and value <= 500, do: value
  defp bounded_count(_value), do: nil

  defp ensure_safe_context(context) do
    if ArtifactSafety.safe?(context), do: context, else: %{}
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp bounded_string(value, limit) when is_binary(value), do: String.slice(value, 0, limit)
  defp bounded_string(_value, _limit), do: nil
end
