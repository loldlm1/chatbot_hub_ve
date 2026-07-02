defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator do
  @moduledoc """
  Validates Agentic Workflow Builder source bundles for schema/routing safety.

  This module does not execute workflow nodes, invoke LLM providers, run tools,
  or authorize data access. It validates metadata that later phases can compile
  or display safely.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ContextMapping
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ContextPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.EdgePredicate
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrant
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ValidationReport

  def validate(source_bundle, opts \\ []) do
    %{report: report} = validate_result(source_bundle, opts)

    if report["valid"] do
      {:ok, report}
    else
      {:error, report}
    end
  end

  def validate_result(source_bundle, opts \\ []) do
    bundle = normalize_source_bundle(source_bundle)
    {schema_definitions, schema_issues} = schema_definitions(bundle)
    {tool_grants, tool_grant_issues} = tool_grants(bundle)
    {context_memory_policy, context_policy_issues} = context_memory_policy(bundle)

    issues =
      artifact_safety_issues(bundle) ++
        source_metadata_issues(bundle) ++
        schema_issues ++
        tool_grant_issues ++
        context_policy_issues ++
        eval_policy_issues(bundle) ++
        schema_ref_issues(bundle, schema_definitions) ++
        tool_grant_ref_issues(bundle, tool_grants) ++
        edge_predicate_issues(bundle, schema_definitions) ++
        context_mapping_issues(bundle, schema_definitions)

    report =
      ValidationReport.build(
        bundle.workflow_key,
        source_bundle_metadata(bundle),
        issues,
        validation_scope: option(opts, :validation_scope, "source_bundle")
      )

    %{
      valid?: report["valid"],
      report: report,
      schema_refs: schema_refs(schema_definitions),
      tool_grant_refs: tool_grant_refs(tool_grants),
      context_memory_policy: context_memory_policy,
      approval_policy: approval_policy(tool_grants)
    }
  end

  defp normalize_source_bundle(%{} = source_bundle) do
    sidecar = value(source_bundle, :sidecar_json, value(source_bundle, :sidecar, %{}))
    compiled = value(source_bundle, :compiled_workflow_json, value(source_bundle, :compiled, %{}))

    workflow_key =
      value(source_bundle, :workflow_key, nil) ||
        get_in_if_map(sidecar, ["workflow", "key"]) ||
        get_in_if_map(compiled, ["workflow_version", "workflow_key"]) ||
        "planned_tool_answer"

    %{
      workflow_key: workflow_key,
      mermaid_source: value(source_bundle, :mermaid_source, nil),
      sidecar_json: safe_map(sidecar),
      compiled_workflow_json: safe_map(compiled),
      mermaid_path:
        value(source_bundle, :mermaid_path, nil) ||
          get_in_if_map(sidecar, ["source", "mermaid_path"]) ||
          get_in_if_map(compiled, ["source_manifest", "mermaid_path"]),
      sidecar_path:
        value(source_bundle, :sidecar_path, nil) ||
          get_in_if_map(compiled, ["source_manifest", "sidecar_path"]),
      compiled_example_path:
        value(source_bundle, :compiled_example_path, nil) ||
          default_compiled_example_path(workflow_key)
    }
  end

  defp normalize_source_bundle(_source_bundle), do: normalize_source_bundle(%{})

  defp artifact_safety_issues(bundle) do
    [
      {:sidecar, bundle.sidecar_json},
      {:compiled, bundle.compiled_workflow_json}
    ]
    |> Enum.flat_map(fn {source, value} ->
      case ArtifactSafety.unsafe_path(value) do
        nil -> []
        path -> [issue("unsafe_schema_metadata", source, json_pointer(path))]
      end
    end)
  end

  defp source_metadata_issues(bundle) do
    []
    |> maybe_issue(
      not is_binary(bundle.mermaid_source) or String.trim(bundle.mermaid_source || "") == "",
      issue("invalid_mermaid_syntax", "mermaid", "#")
    )
    |> maybe_issue(
      get_in_if_map(bundle.sidecar_json, ["workflow", "key"]) !=
        get_in_if_map(bundle.compiled_workflow_json, ["workflow_version", "workflow_key"]),
      issue("mermaid_sidecar_metadata_conflict", "workflow", "#/workflow_key")
    )
  end

  defp schema_definitions(%{compiled_workflow_json: %{"schema_definitions" => definitions}})
       when is_list(definitions) do
    definitions
    |> duplicate_schema_ref_issues()
    |> then(fn duplicate_issues ->
      {definitions, definition_issues} = normalize_schema_definitions(definitions)
      {definitions, duplicate_issues ++ definition_issues}
    end)
  end

  defp schema_definitions(%{sidecar_json: %{"schema_definitions" => definitions}})
       when is_list(definitions) do
    definitions
    |> duplicate_schema_ref_issues()
    |> then(fn duplicate_issues ->
      {definitions, definition_issues} = normalize_schema_definitions(definitions)
      {definitions, duplicate_issues ++ definition_issues}
    end)
  end

  defp schema_definitions(_bundle), do: {[], [issue("schema_ref_not_found", "schema", "#")]}

  defp duplicate_schema_ref_issues(definition_attrs) do
    definition_attrs
    |> Enum.map(&value(&1, :name, nil))
    |> Enum.filter(&is_binary/1)
    |> Enum.frequencies()
    |> Enum.flat_map(fn
      {_name, 1} -> []
      {name, _count} -> [issue("schema_ref_conflict", "schema", "#/schema_definitions/#{name}")]
    end)
  end

  defp normalize_schema_definitions(definition_attrs) do
    definition_attrs
    |> Enum.reduce({[], []}, fn attrs, {definitions, issues} ->
      case normalize_schema_definition(attrs) do
        {:ok, definition, validation_issues} ->
          {[definition | definitions], issues ++ validation_issues}

        {:error, issue} ->
          {definitions, issues ++ [issue]}
      end
    end)
    |> then(fn {definitions, issues} -> {Enum.reverse(definitions), issues} end)
  end

  defp normalize_schema_definition(%{"source" => "app_managed", "name" => name} = attrs) do
    with {:ok, definition} <- SchemaRegistry.fetch_app_managed(name),
         :ok <- validate_definition_hash(attrs, definition) do
      case SchemaValidator.validate_schema(definition) do
        {:ok, _root} ->
          {:ok, definition, []}

        {:error, validation_issues} ->
          {:ok, definition, source_issues(validation_issues, "schema")}
      end
    else
      {:error, :schema_ref_not_found} ->
        {:error, issue("schema_ref_not_found", "schema", "#/schema_definitions/#{name}")}

      {:error, :schema_hash_mismatch} ->
        {:error, issue("schema_hash_mismatch", "schema", "#/schema_definitions/#{name}/hash")}
    end
  end

  defp normalize_schema_definition(%{"source" => "workflow_owned"} = attrs) do
    case SchemaDefinition.from_schema(attrs) do
      {:ok, definition} ->
        case SchemaValidator.validate_schema(definition) do
          {:ok, _root} -> {:ok, definition, []}
          {:error, issues} -> {:ok, definition, source_issues(issues, "schema")}
        end

      {:error, :schema_hash_mismatch} ->
        {:error,
         issue(
           "schema_hash_mismatch",
           "schema",
           "#/schema_definitions/#{value(attrs, :name, "unknown")}/hash"
         )}

      {:error, _reason} ->
        {:error, issue("invalid_schema_definition", "schema", "#/schema_definitions")}
    end
  end

  defp normalize_schema_definition(_attrs),
    do: {:error, issue("invalid_schema_definition", "schema", "#/schema_definitions")}

  defp validate_definition_hash(attrs, %SchemaDefinition{} = definition) do
    case value(attrs, :hash, nil) do
      hash when is_binary(hash) and hash == definition.hash -> :ok
      _hash -> {:error, :schema_hash_mismatch}
    end
  end

  defp schema_ref_issues(bundle, schema_definitions) do
    schema_names =
      schema_definitions
      |> Enum.reject(&is_nil/1)
      |> Enum.map(& &1.name)
      |> MapSet.new()

    sidecar_schema_ref_issues(bundle.sidecar_json, schema_names) ++
      compiled_schema_ref_issues(bundle.compiled_workflow_json, schema_names)
  end

  defp sidecar_schema_ref_issues(%{"agents" => agents}, schema_names) when is_list(agents) do
    agents
    |> Enum.with_index()
    |> Enum.flat_map(fn {agent, index} ->
      case agent do
        %{"type" => "json", "schema_ref" => %{"name" => schema_ref}} ->
          if MapSet.member?(schema_names, schema_ref) do
            []
          else
            [issue("schema_ref_not_found", "sidecar", "#/agents/#{index}/schema_ref")]
          end

        %{"type" => "json"} ->
          [issue("schema_ref_not_found", "sidecar", "#/agents/#{index}/schema_ref")]

        _agent ->
          []
      end
    end)
  end

  defp sidecar_schema_ref_issues(_sidecar_json, _schema_names), do: []

  defp compiled_schema_ref_issues(%{"nodes" => nodes}, schema_names) when is_list(nodes) do
    nodes
    |> Enum.with_index()
    |> Enum.flat_map(fn {node, index} ->
      case node do
        %{"agent_type" => "json", "schema_ref" => schema_ref} when is_binary(schema_ref) ->
          if MapSet.member?(schema_names, schema_ref) do
            []
          else
            [issue("schema_ref_not_found", "compiled", "#/nodes/#{index}/schema_ref")]
          end

        %{"agent_type" => "json"} ->
          [issue("schema_ref_not_found", "compiled", "#/nodes/#{index}/schema_ref")]

        _node ->
          []
      end
    end)
  end

  defp compiled_schema_ref_issues(_compiled_json, _schema_names), do: []

  defp tool_grants(%{sidecar_json: %{"tool_grants" => grants}}),
    do: ToolGrant.normalize_many(grants)

  defp tool_grants(_bundle), do: {[], [ToolGrant.issue("invalid_tool_grant", "#/tool_grants")]}

  defp context_memory_policy(%{sidecar_json: sidecar, compiled_workflow_json: compiled}) do
    ContextPolicy.normalize_bundle(sidecar, compiled)
  end

  defp eval_policy_issues(bundle) do
    sidecar_policy = get_in_if_map(bundle.sidecar_json, ["policies", "eval_gate"])
    compiled_policy = get_in_if_map(bundle.compiled_workflow_json, ["eval_gate_policy"])

    validate_eval_policy(sidecar_policy, "sidecar", "#/policies/eval_gate") ++
      validate_eval_policy(compiled_policy, "compiled", "#/eval_gate_policy")
  end

  defp validate_eval_policy(%{} = policy, source, path) do
    []
    |> maybe_issue(
      policy["required_before_activation"] != true,
      issue("missing_required_eval_gate", source, "#{path}/required_before_activation")
    )
    |> maybe_issue(
      policy["minimum_scope"] != "golden_tasks_for_owner_surface",
      issue("invalid_eval_gate_policy", source, "#{path}/minimum_scope")
    )
    |> maybe_issue(
      not SuiteRegistry.known_suite_ref?(policy["suite_ref"]),
      issue("unknown_eval_suite_ref", source, "#{path}/suite_ref")
    )
    |> maybe_issue(
      not SuiteRegistry.supported_runner?(policy["runner"]),
      issue("unsupported_eval_runner", source, "#{path}/runner")
    )
    |> maybe_issue(
      policy["baseline_strategy"] != "active_assignment_or_thresholds",
      issue("unsupported_eval_baseline_strategy", source, "#{path}/baseline_strategy")
    )
    |> maybe_issue(
      policy["failure_policy"] != "block_activation",
      issue("unsupported_eval_failure_policy", source, "#{path}/failure_policy")
    )
    |> maybe_issue(
      policy["rollback_policy"] != "prior_known_good_only",
      issue("unsupported_eval_rollback_policy", source, "#{path}/rollback_policy")
    )
    |> maybe_issue(
      policy["stale_report_policy"] != "block_activation",
      issue("unsupported_eval_stale_report_policy", source, "#{path}/stale_report_policy")
    )
    |> Kernel.++(rollout_gate_issues(policy["rollout_gate"], source, "#{path}/rollout_gate"))
    |> Kernel.++(kill_switch_issues(policy["kill_switch"], source, "#{path}/kill_switch"))
  end

  defp validate_eval_policy(_policy, source, path) do
    [issue("invalid_eval_gate_policy", source, path)]
  end

  defp rollout_gate_issues(%{} = rollout_gate, source, path) do
    []
    |> maybe_issue(
      not ArtifactSafety.safe?(rollout_gate),
      issue("unsafe_rollout_gate_metadata", source, path)
    )
    |> maybe_issue(
      rollout_gate["mode"] not in ["default_scope", "metadata_only"],
      issue("unsupported_rollout_gate_mode", source, "#{path}/mode")
    )
    |> maybe_issue(
      rollout_gate["environment_source"] != "assignment_environment",
      issue("unsupported_rollout_gate_mode", source, "#{path}/environment_source")
    )
    |> maybe_issue(
      rollout_gate["rollout_scope_source"] != "assignment_rollout_scope",
      issue("unsupported_rollout_gate_mode", source, "#{path}/rollout_scope_source")
    )
  end

  defp rollout_gate_issues(_rollout_gate, source, path) do
    [issue("unsupported_rollout_gate_mode", source, path)]
  end

  defp kill_switch_issues(%{} = kill_switch, source, path) do
    []
    |> maybe_issue(
      not ArtifactSafety.safe?(kill_switch),
      issue("unsafe_kill_switch_metadata", source, path)
    )
    |> maybe_issue(
      kill_switch["supported"] != true,
      issue("invalid_eval_gate_policy", source, "#{path}/supported")
    )
    |> maybe_issue(
      kill_switch["default_state"] != "inactive",
      issue("invalid_eval_gate_policy", source, "#{path}/default_state")
    )
    |> maybe_issue(
      kill_switch["scope"] != "owner_surface_environment_rollout_scope",
      issue("invalid_eval_gate_policy", source, "#{path}/scope")
    )
    |> maybe_issue(
      kill_switch["store_raw_operator_notes"] != false,
      issue("unsafe_kill_switch_metadata", source, "#{path}/store_raw_operator_notes")
    )
  end

  defp kill_switch_issues(_kill_switch, source, path) do
    [issue("invalid_eval_gate_policy", source, path)]
  end

  defp tool_grant_ref_issues(bundle, tool_grants) do
    grant_ids = tool_grants |> Enum.map(& &1.id) |> MapSet.new()

    sidecar_tool_grant_ref_issues(bundle.sidecar_json, grant_ids) ++
      compiled_tool_grant_ref_issues(bundle.compiled_workflow_json, grant_ids)
  end

  defp sidecar_tool_grant_ref_issues(sidecar, grant_ids) do
    sidecar_agent_tool_grant_ref_issues(sidecar, grant_ids) ++
      sidecar_operation_tool_grant_ref_issues(sidecar, grant_ids)
  end

  defp sidecar_agent_tool_grant_ref_issues(%{"agents" => agents}, grant_ids)
       when is_list(agents) do
    agents
    |> Enum.with_index()
    |> Enum.flat_map(fn {agent, index} ->
      case agent do
        %{"type" => "tools", "tool_grant_ref" => grant_ref} when is_binary(grant_ref) ->
          if MapSet.member?(grant_ids, grant_ref) do
            []
          else
            [
              ToolGrant.issue("unknown_tool_grant_ref", "#/agents/#{index}/tool_grant_ref",
                tool_grant_ref: grant_ref
              )
            ]
          end

        %{"type" => "tools"} ->
          [ToolGrant.issue("missing_tool_grant_ref", "#/agents/#{index}/tool_grant_ref")]

        _agent ->
          []
      end
    end)
  end

  defp sidecar_agent_tool_grant_ref_issues(_sidecar, _grant_ids), do: []

  defp sidecar_operation_tool_grant_ref_issues(%{"operations" => operations}, grant_ids)
       when is_list(operations) do
    operations
    |> Enum.with_index()
    |> Enum.flat_map(fn {operation, index} ->
      case operation do
        %{"type" => "execute_tools", "tool_grant_ref" => grant_ref} when is_binary(grant_ref) ->
          if MapSet.member?(grant_ids, grant_ref) do
            []
          else
            [
              ToolGrant.issue("unknown_tool_grant_ref", "#/operations/#{index}/tool_grant_ref",
                tool_grant_ref: grant_ref
              )
            ]
          end

        %{"type" => "execute_tools"} ->
          [ToolGrant.issue("missing_tool_grant_ref", "#/operations/#{index}/tool_grant_ref")]

        _operation ->
          []
      end
    end)
  end

  defp sidecar_operation_tool_grant_ref_issues(_sidecar, _grant_ids), do: []

  defp compiled_tool_grant_ref_issues(%{"nodes" => nodes}, grant_ids) when is_list(nodes) do
    nodes
    |> Enum.with_index()
    |> Enum.flat_map(fn {node, index} ->
      case node do
        %{"agent_type" => "tools", "tool_grant_ref" => grant_ref} when is_binary(grant_ref) ->
          if MapSet.member?(grant_ids, grant_ref) do
            []
          else
            [
              ToolGrant.issue("unknown_tool_grant_ref", "#/nodes/#{index}/tool_grant_ref",
                tool_grant_ref: grant_ref
              )
            ]
          end

        %{"agent_type" => "tools"} ->
          [ToolGrant.issue("missing_tool_grant_ref", "#/nodes/#{index}/tool_grant_ref")]

        %{"operation_type" => "execute_tools", "tool_grant_ref" => grant_ref}
        when is_binary(grant_ref) ->
          if MapSet.member?(grant_ids, grant_ref) do
            []
          else
            [
              ToolGrant.issue("unknown_tool_grant_ref", "#/nodes/#{index}/tool_grant_ref",
                tool_grant_ref: grant_ref
              )
            ]
          end

        %{"operation_type" => "execute_tools"} ->
          [ToolGrant.issue("missing_tool_grant_ref", "#/nodes/#{index}/tool_grant_ref")]

        _node ->
          []
      end
    end)
  end

  defp compiled_tool_grant_ref_issues(_compiled_json, _grant_ids), do: []

  defp edge_predicate_issues(%{compiled_workflow_json: compiled}, schema_definitions) do
    case EdgePredicate.validate_edges(compiled, Enum.reject(schema_definitions, &is_nil/1)) do
      :ok -> []
      {:error, issues} -> source_issues(issues, "compiled")
    end
  end

  defp context_mapping_issues(%{compiled_workflow_json: compiled}, schema_definitions) do
    case ContextMapping.validate_mappings(compiled, Enum.reject(schema_definitions, &is_nil/1)) do
      :ok -> []
      {:error, issues} -> source_issues(issues, "compiled")
    end
  end

  defp source_issues(issues, source) do
    Enum.map(issues, fn
      %{} = issue -> Map.put(issue, :source, source)
      issue -> %{code: to_string(issue), source: source, path: "#"}
    end)
  end

  defp schema_refs(schema_definitions) do
    %{
      "items" =>
        schema_definitions
        |> Enum.reject(&is_nil/1)
        |> Enum.map(&SchemaDefinition.to_ref/1)
    }
  end

  defp tool_grant_refs(tool_grants) do
    %{"items" => Enum.map(tool_grants, &ToolGrant.to_ref/1)}
  end

  defp approval_policy(tool_grants), do: ToolGrant.approval_summary(tool_grants)

  defp source_bundle_metadata(bundle) do
    %{
      "mermaid_path" => bundle.mermaid_path || default_mermaid_path(bundle.workflow_key),
      "sidecar_path" => bundle.sidecar_path || default_sidecar_path(bundle.workflow_key),
      "compiled_example_path" =>
        bundle.compiled_example_path || default_compiled_example_path(bundle.workflow_key)
    }
  end

  defp issue(code, source, path), do: %{code: code, source: to_string(source), path: path}

  defp maybe_issue(issues, true, issue), do: issues ++ [issue]
  defp maybe_issue(issues, false, _issue), do: issues

  defp json_pointer([]), do: "#"

  defp json_pointer(path) do
    "#" <>
      Enum.reduce(path, "", fn part, acc ->
        escaped =
          part
          |> to_string()
          |> String.replace("~", "~0")
          |> String.replace("/", "~1")

        acc <> "/" <> escaped
      end)
  end

  defp value(%{} = map, key, default) do
    Map.get(map, key, Map.get(map, to_string(key), default))
  end

  defp value(_map, _key, default), do: default

  defp option(opts, key, default) do
    case List.keyfind(opts, key, 0) || List.keyfind(opts, to_string(key), 0) do
      {_key, value} -> value
      nil -> default
    end
  end

  defp get_in_if_map(%{} = map, path), do: get_in(map, path)
  defp get_in_if_map(_map, _path), do: nil

  defp safe_map(%{} = map), do: map
  defp safe_map(_value), do: %{}

  defp default_mermaid_path(workflow_key),
    do: "docs/diagrams/agentic-workflow-builder/#{workflow_key}.mmd"

  defp default_sidecar_path(workflow_key),
    do: "docs/fixtures/agentic-workflow-builder/#{workflow_key}.sidecar.json"

  defp default_compiled_example_path(workflow_key),
    do: "docs/fixtures/agentic-workflow-builder/#{workflow_key}.compiled.example.json"
end
