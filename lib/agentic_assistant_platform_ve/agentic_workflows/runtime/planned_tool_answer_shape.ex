defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerShape do
  @moduledoc """
  Validates the exact `planned_tool_answer` compiled shape supported for Phase 67
  live assignment-backed execution.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow

  @workflow_key "planned_tool_answer"
  @expected_nodes ~w(
    turn_start
    assemble_context
    planner_initial
    tool_orchestrator
    execute_tools
    planner_review
    planner_terminal
    final_answer
    respond_fast_path
    needs_clarification
    respond
    failed_public_safe
  )
  @expected_edges ~w(
    edge.start.context
    edge.context.planner_initial
    edge.planner_initial.fast_response
    edge.planner_initial.clarify
    edge.planner_initial.final
    edge.planner_initial.tools
    edge.tools.execute
    edge.tools.failed
    edge.execute.planner_review
    edge.execute.planner_terminal
    edge.planner_review.tools
    edge.planner_review.final
    edge.planner_review.clarify
    edge.planner_review.terminal
    edge.planner_terminal.fast_response
    edge.planner_terminal.clarify
    edge.planner_terminal.final
    edge.final.respond
    edge.final.failed
    edge.fast_response.respond
    edge.clarify.respond
  )
  @expected_tool_grant "grant.storefront_catalog_read_only"
  @allowed_tools ~w(search_catalog search_products get_product_context get_live_facts)

  def validate(%CompiledWorkflow{} = workflow) do
    issues =
      []
      |> maybe_issue(workflow.workflow_key != @workflow_key, "unsupported_workflow_key")
      |> maybe_issue(not ArtifactSafety.safe?(plain(workflow)), "unsafe_compiled_workflow")
      |> maybe_issue(workflow.start_node_id != "turn_start", "unsupported_start_node")
      |> maybe_issue(
        Enum.sort(workflow.terminal_node_ids || []) != Enum.sort(~w(respond failed_public_safe)),
        "unsupported_terminal_nodes"
      )
      |> Kernel.++(node_issues(workflow))
      |> Kernel.++(edge_issues(workflow))
      |> Kernel.++(limit_issues(workflow))
      |> Kernel.++(schema_issues(workflow))
      |> Kernel.++(tool_grant_issues(workflow))
      |> Kernel.++(context_policy_issues(workflow))

    if issues == [], do: :ok, else: {:error, Enum.reverse(issues)}
  end

  def validate(_workflow), do: {:error, [issue("invalid_compiled_workflow")]}

  def valid?(%CompiledWorkflow{} = workflow), do: validate(workflow) == :ok
  def valid?(_workflow), do: false

  defp node_issues(%CompiledWorkflow{} = workflow) do
    node_ids = workflow.nodes |> Enum.map(& &1.id) |> Enum.sort()

    []
    |> maybe_issue(node_ids != Enum.sort(@expected_nodes), "unsupported_node_set")
    |> Kernel.++(node_spec_issues(workflow.node_index || %{}))
  end

  defp node_spec_issues(node_index) do
    [
      node_issue(node_index, "assemble_context", :operation_type, "assemble_context"),
      node_issue(
        node_index,
        "assemble_context",
        :policy_ref,
        "policy.context.storefront_context_v1"
      ),
      node_issue(node_index, "planner_initial", :agent_type, "json"),
      node_issue(node_index, "planner_initial", :stage, "initial_plan"),
      node_issue(node_index, "planner_initial", :schema_ref, "assistant_turn_plan"),
      node_issue(node_index, "tool_orchestrator", :agent_type, "tools"),
      node_issue(node_index, "tool_orchestrator", :tool_grant_ref, @expected_tool_grant),
      node_issue(node_index, "execute_tools", :operation_type, "execute_tools"),
      node_issue(node_index, "execute_tools", :side_effect_class, "read_only"),
      node_issue(node_index, "execute_tools", :tool_grant_ref, @expected_tool_grant),
      node_issue(node_index, "planner_review", :stage, "evidence_review"),
      node_issue(node_index, "planner_terminal", :stage, "terminal_decision"),
      node_issue(node_index, "final_answer", :schema_ref, "assistant_answer")
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp node_issue(node_index, node_id, field, expected) do
    case Map.get(node_index, node_id) do
      %{^field => ^expected} -> nil
      _node -> issue("unsupported_node_shape", "#/nodes/#{node_id}/#{field}")
    end
  end

  defp edge_issues(%CompiledWorkflow{} = workflow) do
    edge_ids = workflow.edges |> Enum.map(& &1.id) |> Enum.sort()
    maybe_issue([], edge_ids != Enum.sort(@expected_edges), "unsupported_edge_set")
  end

  defp limit_issues(%CompiledWorkflow{hard_limits: limits}) when is_map(limits) do
    []
    |> maybe_issue(limits["max_llm_attempts_per_turn"] != 7, "unsupported_llm_limit")
    |> maybe_issue(limits["max_tool_rounds"] != 3, "unsupported_tool_round_limit")
    |> maybe_issue(limits["max_planner_attempts"] != 3, "unsupported_planner_limit")
  end

  defp limit_issues(_workflow), do: [issue("missing_loop_limits")]

  defp schema_issues(%CompiledWorkflow{} = workflow) do
    schema_names = workflow.schema_definitions |> Enum.map(& &1.name) |> Enum.sort()

    maybe_issue(
      [],
      schema_names != ~w(assistant_answer assistant_turn_plan),
      "unsupported_schema_set"
    )
  end

  defp tool_grant_issues(%CompiledWorkflow{tool_grants: [grant]}) do
    tool_names = grant.tools |> Enum.map(&tool_name/1) |> Enum.sort()

    []
    |> maybe_issue(grant.id != @expected_tool_grant, "unsupported_tool_grant")
    |> maybe_issue(grant.side_effect_class != "read_only", "unsupported_tool_side_effect")
    |> maybe_issue(grant.approval_required != false, "approval_required_not_supported")
    |> maybe_issue(Enum.sort(@allowed_tools) != tool_names, "unsupported_tool_set")
  end

  defp tool_grant_issues(_workflow), do: [issue("unsupported_tool_grant")]

  defp tool_name(%{name: name}) when is_binary(name), do: name
  defp tool_name(%{"name" => name}) when is_binary(name), do: name
  defp tool_name(_tool), do: nil

  defp context_policy_issues(%CompiledWorkflow{context_policy: policy}) when is_map(policy) do
    []
    |> maybe_issue(
      policy["id"] != "policy.context.storefront_context_v1",
      "unsupported_context_policy"
    )
    |> maybe_issue(
      get_in(policy, ["agent_memory", "mode"]) != "read_only",
      "unsupported_memory_mode"
    )
    |> maybe_issue(
      get_in(policy, ["agent_memory", "write_executable"]) != false,
      "memory_write_not_supported"
    )
    |> maybe_issue(
      get_in(policy, ["retrieval", "scope"]) != "owner_derived",
      "unsupported_retrieval_scope"
    )
    |> maybe_issue(
      get_in(policy, ["organization_scope", "allow_global_tenant_search"]) != false,
      "global_tenant_search_not_supported"
    )
    |> maybe_issue(
      policy["prompt_content_visibility"] != "metadata_only",
      "prompt_content_not_metadata_only"
    )
  end

  defp context_policy_issues(_workflow), do: [issue("unsupported_context_policy")]

  defp maybe_issue(issues, true, code), do: [issue(code) | issues]
  defp maybe_issue(issues, false, _code), do: issues

  defp issue(code, path \\ "#") do
    %{code: code, path: path, source: "phase_67_live_shape"}
  end

  defp plain(value) when is_list(value), do: Enum.map(value, &plain/1)

  defp plain(%_struct{} = value) do
    value
    |> Map.from_struct()
    |> plain()
  end

  defp plain(%{} = value) do
    Map.new(value, fn {key, nested_value} -> {key, plain(nested_value)} end)
  end

  defp plain(value), do: value
end
