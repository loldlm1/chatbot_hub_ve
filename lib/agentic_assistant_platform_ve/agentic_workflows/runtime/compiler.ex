defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler do
  @moduledoc """
  Compiles validated workflow artifacts into executable runtime structs.

  This compiler accepts compiled workflow JSON only. Mermaid and sidecar
  authoring concerns remain outside the runtime boundary.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ContextMapping
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ContextPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.EdgePredicate
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ApprovalPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrant
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompileError
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Condition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Edge
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Node

  @runtime_kind "compiled_agentic_workflow"
  @terminal_types ~w(start respond respond_fast_path needs_clarification failed_public_safe)
  @operation_types ~w(assemble_context execute_tools)
  @agent_types ~w(json tools)
  @planner_stages ~w(initial_plan evidence_review terminal_decision)
  @required_hard_limits ~w(max_llm_attempts_per_turn max_tool_rounds max_planner_attempts)
  @hash_regex ~r/^[a-f0-9]{64}$/

  def compile(%{} = compiled_json) do
    {schema_definitions, schema_issues} = schema_definitions(compiled_json)
    {tool_grants, tool_grant_issues} = tool_grants(compiled_json)
    {nodes, node_issues} = nodes(compiled_json)
    {edges, edge_issues} = edges(compiled_json, nodes)
    {context_policy, context_policy_issues} = context_policy(compiled_json)

    validation_issues =
      compiled_json
      |> runtime_validation_issues(schema_definitions)
      |> Kernel.++(schema_issues)

    issues =
      compiled_json
      |> base_issues()
      |> Kernel.++(source_manifest_issues(compiled_json))
      |> Kernel.++(execution_issues(compiled_json, edges))
      |> Kernel.++(tool_grant_issues)
      |> Kernel.++(executable_tool_grant_issues(tool_grants))
      |> Kernel.++(tool_grant_ref_issues(nodes, tool_grants))
      |> Kernel.++(context_policy_issues)
      |> Kernel.++(context_policy_ref_issues(nodes, context_policy))
      |> Kernel.++(node_issues)
      |> Kernel.++(edge_issues)
      |> Kernel.++(validation_issues)

    if issues == [] do
      {:ok,
       %CompiledWorkflow{
         workflow_key: get_in_value(compiled_json, ["workflow_version", "workflow_key"]),
         compiler: safe_string_map(value(compiled_json, "compiler", %{})),
         source_manifest: safe_string_map(value(compiled_json, "source_manifest", %{})),
         start_node_id: get_in_value(compiled_json, ["execution", "start_node_id"]),
         terminal_node_ids: get_in_value(compiled_json, ["execution", "terminal_node_ids"]),
         hard_limits: get_in_value(compiled_json, ["execution", "hard_limits"]),
         nodes: nodes,
         edges: edges,
         node_index: Map.new(nodes, &{&1.id, &1}),
         schema_definitions: schema_definitions,
         tool_grants: tool_grants,
         tool_grant_index: Map.new(tool_grants, &{&1.id, &1}),
         context_policy: context_policy,
         memory_policy: memory_policy(context_policy),
         retrieval_policy: retrieval_policy(context_policy),
         manifest_projection_policy: manifest_projection_policy(context_policy),
         context_mappings: value(compiled_json, "context_mappings", []),
         audit_projection: value(compiled_json, "audit_projection", %{})
       }}
    else
      {:error, CompileError.new(issues)}
    end
  end

  def compile(_compiled_json) do
    {:error, CompileError.new([issue("invalid_compiled_workflow", "#")])}
  end

  def compile!(compiled_json) do
    case compile(compiled_json) do
      {:ok, compiled_workflow} -> compiled_workflow
      {:error, %CompileError{} = error} -> raise error
    end
  end

  defp base_issues(compiled_json) do
    []
    |> maybe_issue(not ArtifactSafety.safe?(compiled_json), "unsafe_runtime_artifact", "#")
    |> maybe_issue(
      truthy?(value(compiled_json, "example")),
      "example_runtime_artifact",
      "#/example"
    )
    |> maybe_issue(
      truthy?(value(compiled_json, "not_runtime_artifact")),
      "not_runtime_artifact",
      "#/not_runtime_artifact"
    )
    |> maybe_issue(
      value(compiled_json, "kind") != @runtime_kind,
      "unsupported_runtime_kind",
      "#/kind"
    )
    |> maybe_issue(
      not valid_compiler?(value(compiled_json, "compiler")),
      "invalid_compiler",
      "#/compiler"
    )
    |> maybe_issue(
      not is_binary(get_in_value(compiled_json, ["workflow_version", "workflow_key"])),
      "invalid_workflow_version",
      "#/workflow_version/workflow_key"
    )
    |> maybe_issue(
      not valid_audit_projection?(value(compiled_json, "audit_projection")),
      "unsafe_audit_projection",
      "#/audit_projection"
    )
  end

  defp source_manifest_issues(compiled_json) do
    manifest = value(compiled_json, "source_manifest", %{})

    Enum.reduce(~w(graph_hash sidecar_hash compiled_hash), [], fn field, issues ->
      maybe_issue(
        issues,
        not valid_hash?(value(manifest, field)),
        "invalid_source_hash",
        "#/source_manifest/#{field}"
      )
    end)
    |> maybe_issue(
      value(manifest, "hash_status") != "computed",
      "invalid_hash_status",
      "#/source_manifest/hash_status"
    )
  end

  defp execution_issues(compiled_json, edges) do
    execution = value(compiled_json, "execution", %{})
    hard_limits = value(execution, "hard_limits", %{})
    start_node_id = value(execution, "start_node_id")
    terminal_node_ids = value(execution, "terminal_node_ids")

    []
    |> maybe_issue(
      not is_binary(start_node_id),
      "missing_start_node",
      "#/execution/start_node_id"
    )
    |> maybe_issue(
      not nonempty_string_list?(terminal_node_ids),
      "invalid_terminal_nodes",
      "#/execution/terminal_node_ids"
    )
    |> Kernel.++(hard_limit_issues(hard_limits))
    |> maybe_issue(
      graph_has_cycle?(edges) and hard_limit_issues(hard_limits) != [],
      "missing_loop_cap",
      "#/execution/hard_limits"
    )
  end

  defp hard_limit_issues(hard_limits) when is_map(hard_limits) do
    Enum.flat_map(@required_hard_limits, fn field ->
      case value(hard_limits, field) do
        limit when is_integer(limit) and limit > 0 -> []
        _limit -> [issue("missing_hard_limit", "#/execution/hard_limits/#{field}")]
      end
    end)
  end

  defp hard_limit_issues(_hard_limits),
    do: [issue("missing_hard_limit", "#/execution/hard_limits")]

  defp schema_definitions(%{"schema_definitions" => definitions}) when is_list(definitions) do
    definitions
    |> Enum.reduce({[], []}, fn attrs, {definitions, issues} ->
      case normalize_schema_definition(attrs) do
        {:ok, definition} -> {[definition | definitions], issues}
        {:error, issue} -> {definitions, [issue | issues]}
        {:error, issue, extra_issues} -> {definitions, [issue | extra_issues] ++ issues}
      end
    end)
    |> then(fn {definitions, issues} -> {Enum.reverse(definitions), Enum.reverse(issues)} end)
  end

  defp schema_definitions(_compiled_json),
    do: {[], [issue("schema_ref_not_found", "#/schema_definitions")]}

  defp tool_grants(%{"tool_grants" => grants}) when is_list(grants) do
    ToolGrant.normalize_many(grants)
  end

  defp tool_grants(_compiled_json),
    do: {[], [issue("invalid_tool_grant", "#/tool_grants")]}

  defp context_policy(compiled_json) do
    case ContextPolicy.normalize(value(compiled_json, "context_policy"), path: "#/context_policy") do
      {:ok, policy} -> {ContextPolicy.to_summary(policy), []}
      {:error, issues} -> {%{}, issues}
    end
  end

  defp memory_policy(%{} = context_policy) do
    %{
      "agent_memory" => value(context_policy, "agent_memory", %{}),
      "recent_messages" => value(context_policy, "recent_messages", %{}),
      "compaction" => value(context_policy, "compaction", %{})
    }
  end

  defp retrieval_policy(%{} = context_policy) do
    %{
      "retrieval" => value(context_policy, "retrieval", %{}),
      "organization_scope" => value(context_policy, "organization_scope", %{})
    }
  end

  defp manifest_projection_policy(%{} = context_policy) do
    %{
      "manifest_projection" => value(context_policy, "manifest_projection", %{}),
      "workflow_state_projection" => value(context_policy, "workflow_state_projection", %{})
    }
  end

  defp executable_tool_grant_issues(tool_grants) do
    Enum.flat_map(tool_grants, fn
      %ToolGrant{approval_required: true} = grant ->
        [issue("tool_approval_missing", "#/tool_grants/#{safe_path_part(grant.id)}")]

      %ToolGrant{} = grant ->
        if ApprovalPolicy.executable_in_phase62?(grant.side_effect_class) do
          []
        else
          [issue("unauthorized_tool_call", "#/tool_grants/#{safe_path_part(grant.id)}")]
        end
    end)
  end

  defp normalize_schema_definition(%{"source" => "app_managed", "name" => name} = attrs) do
    with {:ok, %SchemaDefinition{} = definition} <- SchemaRegistry.fetch_app_managed(name),
         :ok <- validate_schema_hash(attrs, definition),
         {:ok, _root} <- SchemaValidator.validate_schema(definition) do
      {:ok, definition}
    else
      {:error, :schema_ref_not_found} ->
        {:error, issue("schema_ref_not_found", "#/schema_definitions/#{safe_path_part(name)}")}

      {:error, :schema_hash_mismatch} ->
        {:error,
         issue("schema_hash_mismatch", "#/schema_definitions/#{safe_path_part(name)}/hash")}

      {:error, validation_issues} when is_list(validation_issues) ->
        {:error,
         issue("invalid_schema_definition", "#/schema_definitions/#{safe_path_part(name)}"),
         validation_issues}
    end
  end

  defp normalize_schema_definition(%{"source" => "workflow_owned"} = attrs) do
    with {:ok, %SchemaDefinition{} = definition} <- SchemaDefinition.from_schema(attrs),
         {:ok, _root} <- SchemaValidator.validate_schema(definition) do
      {:ok, definition}
    else
      {:error, :schema_hash_mismatch} ->
        {:error,
         issue(
           "schema_hash_mismatch",
           "#/schema_definitions/#{safe_path_part(value(attrs, "name", "unknown"))}/hash"
         )}

      {:error, validation_issues} when is_list(validation_issues) ->
        {:error, issue("invalid_schema_definition", "#/schema_definitions"), validation_issues}

      {:error, _reason} ->
        {:error, issue("invalid_schema_definition", "#/schema_definitions")}
    end
  end

  defp normalize_schema_definition(_attrs),
    do: {:error, issue("invalid_schema_definition", "#/schema_definitions")}

  defp validate_schema_hash(attrs, %SchemaDefinition{} = definition) do
    case value(attrs, "hash") do
      hash when is_binary(hash) and hash == definition.hash -> :ok
      _hash -> {:error, :schema_hash_mismatch}
    end
  end

  defp nodes(%{"nodes" => node_maps}) when is_list(node_maps) do
    nodes =
      node_maps
      |> Enum.map(&normalize_node/1)

    normalized_nodes =
      nodes
      |> Enum.flat_map(fn
        {:ok, node} -> [node]
        _error -> []
      end)

    issues =
      nodes
      |> Enum.flat_map(fn
        {:ok, _node} -> []
        {:error, issues} -> issues
      end)
      |> Kernel.++(duplicate_id_issues(normalized_nodes, "duplicate_node_id", "#/nodes"))

    {normalized_nodes, issues}
  end

  defp nodes(_compiled_json), do: {[], [issue("invalid_node", "#/nodes")]}

  defp normalize_node(%{} = attrs) do
    id = value(attrs, "id")
    kind = value(attrs, "kind")

    cond do
      not is_binary(id) or id == "" ->
        {:error, [issue("invalid_node", "#/nodes/id")]}

      kind == "terminal" ->
        terminal_node(id, attrs)

      kind == "operation" ->
        operation_node(id, attrs)

      kind == "agent" ->
        agent_node(id, attrs)

      true ->
        {:error, [issue("unsupported_node_kind", "#/nodes/#{safe_path_part(id)}/kind")]}
    end
  end

  defp normalize_node(_attrs), do: {:error, [issue("invalid_node", "#/nodes")]}

  defp terminal_node(id, attrs) do
    terminal_type = value(attrs, "terminal_type")

    if terminal_type in @terminal_types do
      {:ok, %Node{id: id, kind: "terminal", terminal_type: terminal_type}}
    else
      {:error, [issue("invalid_terminal", "#/nodes/#{safe_path_part(id)}/terminal_type")]}
    end
  end

  defp operation_node(id, attrs) do
    operation_type = value(attrs, "operation_type")

    if operation_type in @operation_types do
      {:ok,
       %Node{
         id: id,
         kind: "operation",
         operation_type: operation_type,
         policy_ref: string_or_nil(value(attrs, "policy_ref")),
         tool_grant_ref: string_or_nil(value(attrs, "tool_grant_ref")),
         side_effect_class: string_or_nil(value(attrs, "side_effect_class"))
       }}
    else
      {:error,
       [issue("unsupported_operation_type", "#/nodes/#{safe_path_part(id)}/operation_type")]}
    end
  end

  defp agent_node(id, attrs) do
    agent_type = value(attrs, "agent_type")
    stage = string_or_nil(value(attrs, "stage"))

    cond do
      agent_type not in @agent_types ->
        {:error, [issue("unsupported_agent_type", "#/nodes/#{safe_path_part(id)}/agent_type")]}

      agent_type == "json" and not is_binary(value(attrs, "schema_ref")) ->
        {:error, [issue("schema_ref_not_found", "#/nodes/#{safe_path_part(id)}/schema_ref")]}

      agent_type == "tools" and not is_binary(value(attrs, "tool_grant_ref")) ->
        {:error,
         [issue("missing_tool_grant_ref", "#/nodes/#{safe_path_part(id)}/tool_grant_ref")]}

      is_binary(stage) and stage not in @planner_stages ->
        {:error, [issue("invalid_planner_stage", "#/nodes/#{safe_path_part(id)}/stage")]}

      true ->
        {:ok,
         %Node{
           id: id,
           kind: "agent",
           agent_ref: string_or_nil(value(attrs, "agent_ref")),
           agent_type: agent_type,
           stage: stage,
           schema_ref: string_or_nil(value(attrs, "schema_ref")),
           tool_grant_ref: string_or_nil(value(attrs, "tool_grant_ref")),
           allowed_next_actions_source: string_or_nil(value(attrs, "allowed_next_actions_source"))
         }}
    end
  end

  defp edges(%{"edges" => edge_maps}, nodes) when is_list(edge_maps) do
    node_ids = nodes |> Enum.map(& &1.id) |> MapSet.new()

    edges =
      edge_maps
      |> Enum.map(&edge(&1, node_ids))

    normalized_edges =
      edges
      |> Enum.flat_map(fn
        {:ok, edge} -> [edge]
        _error -> []
      end)

    issues =
      edges
      |> Enum.flat_map(fn
        {:ok, _edge} -> []
        {:error, issues} -> issues
      end)
      |> Kernel.++(duplicate_id_issues(normalized_edges, "duplicate_edge_id", "#/edges"))

    {normalized_edges, issues}
  end

  defp edges(_compiled_json, _nodes), do: {[], [issue("invalid_edge", "#/edges")]}

  defp edge(%{} = attrs, node_ids) do
    id = value(attrs, "id")
    from = value(attrs, "from")
    to = value(attrs, "to")

    issues =
      []
      |> maybe_issue(not is_binary(id) or id == "", "invalid_edge", "#/edges/id")
      |> maybe_issue(
        not MapSet.member?(node_ids, from),
        "unknown_edge_node",
        "#/edges/#{safe_path_part(id)}/from"
      )
      |> maybe_issue(
        not MapSet.member?(node_ids, to),
        "unknown_edge_node",
        "#/edges/#{safe_path_part(id)}/to"
      )

    with [] <- issues,
         {:ok, condition} <- edge_condition(value(attrs, "condition")) do
      {:ok, %Edge{id: id, from: from, to: to, condition: condition}}
    else
      {:error, condition_issues} -> {:error, condition_issues}
      issues when is_list(issues) -> {:error, issues}
    end
  end

  defp edge(_attrs, _node_ids), do: {:error, [issue("invalid_edge", "#/edges")]}

  defp edge_condition(nil), do: {:ok, nil}

  defp edge_condition(%{} = condition) do
    case EdgePredicate.normalize(condition) do
      {:ok, normalized} -> {:ok, Condition.from_normalized(normalized)}
      {:error, issues} -> {:error, issues}
    end
  end

  defp edge_condition(_condition),
    do: {:error, [issue("invalid_edge_predicate", "#/edges/condition")]}

  defp runtime_validation_issues(compiled_json, schema_definitions) do
    edge_issues =
      case EdgePredicate.validate_edges(compiled_json, schema_definitions) do
        :ok -> []
        {:error, issues} -> issues
      end

    mapping_issues =
      case ContextMapping.validate_mappings(compiled_json, schema_definitions) do
        :ok -> []
        {:error, issues} -> issues
      end

    edge_issues ++ mapping_issues
  end

  defp tool_grant_ref_issues(nodes, tool_grants) do
    grant_index = Map.new(tool_grants, &{&1.id, &1})

    nodes
    |> Enum.flat_map(&node_grant_ref_issues(&1, grant_index))
  end

  defp node_grant_ref_issues(%Node{kind: "agent", agent_type: "tools"} = node, grant_index) do
    grant_ref_issue(node, grant_index)
  end

  defp node_grant_ref_issues(
         %Node{kind: "operation", operation_type: "execute_tools"} = node,
         grant_index
       ) do
    node
    |> grant_ref_issue(grant_index)
    |> Kernel.++(operation_grant_issues(node, grant_index))
  end

  defp node_grant_ref_issues(_node, _grant_index), do: []

  defp context_policy_ref_issues(nodes, %{"context_policy_ref" => policy_ref})
       when is_binary(policy_ref) do
    nodes
    |> Enum.flat_map(fn
      %Node{kind: "operation", operation_type: "assemble_context", policy_ref: ^policy_ref} ->
        []

      %Node{kind: "operation", operation_type: "assemble_context"} = node ->
        [
          ContextPolicy.issue(
            "context_policy_ref_not_found",
            "#/nodes/#{safe_path_part(node.id)}/policy_ref",
            policy_ref: node.policy_ref
          )
        ]

      _node ->
        []
    end)
  end

  defp context_policy_ref_issues(nodes, _context_policy) do
    nodes
    |> Enum.flat_map(fn
      %Node{kind: "operation", operation_type: "assemble_context"} = node ->
        [
          ContextPolicy.issue(
            "context_policy_ref_not_found",
            "#/nodes/#{safe_path_part(node.id)}/policy_ref",
            policy_ref: node.policy_ref
          )
        ]

      _node ->
        []
    end)
  end

  defp grant_ref_issue(%Node{tool_grant_ref: nil} = node, _grant_index) do
    [issue("missing_tool_grant_ref", "#/nodes/#{safe_path_part(node.id)}/tool_grant_ref")]
  end

  defp grant_ref_issue(%Node{tool_grant_ref: grant_ref} = node, grant_index) do
    if Map.has_key?(grant_index, grant_ref) do
      []
    else
      [issue("unknown_tool_grant_ref", "#/nodes/#{safe_path_part(node.id)}/tool_grant_ref")]
    end
  end

  defp operation_grant_issues(
         %Node{tool_grant_ref: grant_ref, side_effect_class: side_effect_class} = node,
         grant_index
       )
       when is_binary(grant_ref) do
    case Map.fetch(grant_index, grant_ref) do
      {:ok, %ToolGrant{side_effect_class: ^side_effect_class}}
      when is_binary(side_effect_class) ->
        []

      {:ok, %ToolGrant{}} ->
        [
          issue(
            "tool_side_effect_class_mismatch",
            "#/nodes/#{safe_path_part(node.id)}/side_effect_class"
          )
        ]

      :error ->
        []
    end
  end

  defp operation_grant_issues(_node, _grant_index), do: []

  defp graph_has_cycle?(edges) do
    adjacency =
      edges
      |> Enum.group_by(& &1.from, & &1.to)

    Enum.any?(Map.keys(adjacency), &cycle_from?(&1, &1, adjacency, MapSet.new()))
  end

  defp cycle_from?(start, node, adjacency, visited) do
    adjacency
    |> Map.get(node, [])
    |> Enum.any?(fn next ->
      cond do
        next == start -> true
        MapSet.member?(visited, next) -> false
        true -> cycle_from?(start, next, adjacency, MapSet.put(visited, node))
      end
    end)
  end

  defp duplicate_id_issues(items, code, path) do
    items
    |> Enum.map(& &1.id)
    |> Enum.frequencies()
    |> Enum.flat_map(fn
      {_id, 1} -> []
      {id, _count} -> [issue(code, "#{path}/#{safe_path_part(id)}")]
    end)
  end

  defp valid_compiler?(%{} = compiler) do
    non_placeholder_string?(value(compiler, "name")) and
      non_placeholder_string?(value(compiler, "version")) and
      non_placeholder_string?(value(compiler, "contract_version"))
  end

  defp valid_compiler?(_compiler), do: false

  defp valid_audit_projection?(%{} = audit_projection), do: ArtifactSafety.safe?(audit_projection)
  defp valid_audit_projection?(_audit_projection), do: false

  defp valid_hash?(value) when is_binary(value) do
    String.match?(value, @hash_regex) and not SchemaDefinition.placeholder_hash?(value)
  end

  defp valid_hash?(_value), do: false

  defp non_placeholder_string?(value) when is_binary(value) do
    String.trim(value) != "" and not SchemaDefinition.placeholder_hash?(value)
  end

  defp non_placeholder_string?(_value), do: false

  defp nonempty_string_list?(values) when is_list(values) do
    values != [] and Enum.all?(values, &(is_binary(&1) and &1 != ""))
  end

  defp nonempty_string_list?(_values), do: false

  defp maybe_issue(issues, true, code, path), do: issues ++ [issue(code, path)]
  defp maybe_issue(issues, false, _code, _path), do: issues

  defp issue(code, path), do: SchemaValidator.issue(code, path)

  defp value(map, key, default \\ nil)

  # Keys originate only from literal paths and fixed field lists in this module.
  # sobelow_skip ["DOS.StringToAtom"]
  defp value(%{} = map, key, default) when is_binary(key) do
    Map.get(map, key, Map.get(map, String.to_atom(key), default))
  rescue
    ArgumentError -> Map.get(map, key, default)
  end

  defp value(_map, _key, default), do: default

  defp get_in_value(map, keys) do
    Enum.reduce_while(keys, map, fn key, current ->
      case value(current, key, :missing) do
        :missing -> {:halt, nil}
        value -> {:cont, value}
      end
    end)
  end

  defp safe_string_map(%{} = map) do
    Map.new(map, fn {key, value} -> {to_string(key), value} end)
  end

  defp safe_string_map(_map), do: %{}

  defp string_or_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp string_or_nil(_value), do: nil

  defp truthy?(value), do: value in [true, "true", 1, "1"]

  defp safe_path_part(value) when is_binary(value) and value != "" do
    value
    |> String.replace("~", "~0")
    |> String.replace("/", "~1")
  end

  defp safe_path_part(_value), do: "unknown"
end
