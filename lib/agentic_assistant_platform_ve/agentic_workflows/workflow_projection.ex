defmodule AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowProjection do
  @moduledoc """
  Builds safe UI projections for workflow-builder admin screens.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  @max_inline_text 500
  @max_block_text 20_000
  @redacted "[redacted unsafe value]"

  def from_version(nil), do: nil

  def from_version(%WorkflowVersion{} = version) do
    sidecar = version.sidecar_json || %{}
    compiled = version.compiled_workflow_json || %{}

    %{
      workflow_key:
        get_in(compiled, ["workflow_version", "workflow_key"]) ||
          get_in(sidecar, ["workflow", "key"]),
      version_number: version.version_number,
      version_public_id: version.public_id,
      version_label: safe_text(version.version_label),
      validation_status: version.validation_status,
      hash_status: safe_text(version.hash_status),
      graph_hash: safe_text(version.graph_hash),
      compiled_hash: safe_text(version.compiled_hash),
      compiler: compiler(version, compiled),
      source_manifest: source_manifest(version, compiled),
      mermaid_source: safe_block_text(version.mermaid_source),
      summary: summary(version, compiled, sidecar),
      agents: agents(sidecar),
      operations: operations(sidecar),
      nodes: nodes(compiled),
      edges: edges(compiled),
      terminal_nodes: terminal_nodes(compiled),
      schemas: schemas(compiled, sidecar),
      prompts: prompts(sidecar),
      tool_grants: tool_grants(compiled, sidecar),
      policies: policies(version, compiled, sidecar),
      validation_issues: validation_issues(version.validation_report_json)
    }
  end

  defp agents(%{"agents" => agents}) when is_list(agents) do
    agents
    |> Enum.map(fn agent ->
      %{
        id: safe_text(agent["id"]),
        name: safe_text(agent["custom_name"]),
        type: safe_text(agent["type"]),
        schema_ref: safe_text(get_in(agent, ["schema_ref", "name"])),
        schema_version: safe_text(get_in(agent, ["schema_ref", "version"])),
        schema_hash: safe_text(get_in(agent, ["schema_ref", "hash"])),
        tool_grant_ref: safe_text(agent["tool_grant_ref"]),
        prompt_count: length(list(agent["prompt_refs"])),
        allowed_stages: safe_list(agent["allowed_stages"]),
        output_projection: safe_text(agent["output_projection"])
      }
    end)
    |> sort_by(:id)
  end

  defp agents(_sidecar), do: []

  defp operations(%{"operations" => operations}) when is_list(operations) do
    operations
    |> Enum.map(fn operation ->
      %{
        id: safe_text(operation["id"]),
        type: safe_text(operation["type"]),
        policy_ref: safe_text(operation["policy_ref"]),
        tool_grant_ref: safe_text(operation["tool_grant_ref"])
      }
    end)
    |> sort_by(:id)
  end

  defp operations(_sidecar), do: []

  defp nodes(%{"nodes" => nodes}) when is_list(nodes) do
    nodes
    |> Enum.map(fn node ->
      %{
        id: safe_text(node["id"]),
        kind: safe_text(node["kind"]),
        label:
          safe_text(node["label"] || node["name"] || node["agent_ref"] || node["operation_type"]),
        terminal_type: safe_text(node["terminal_type"]),
        stage: safe_text(node["stage"]),
        agent_ref: safe_text(node["agent_ref"]),
        agent_type: safe_text(node["agent_type"]),
        operation_type: safe_text(node["operation_type"]),
        policy_ref: safe_text(node["policy_ref"]),
        schema_ref: safe_text(node["schema_ref"]),
        tool_grant_ref: safe_text(node["tool_grant_ref"]),
        allowed_next_actions_source: safe_text(node["allowed_next_actions_source"])
      }
    end)
    |> sort_by(:id)
  end

  defp nodes(_compiled), do: []

  defp edges(%{"edges" => edges}) when is_list(edges) do
    edges
    |> Enum.map(fn edge ->
      %{
        id: safe_text(edge["id"]),
        from: safe_text(edge["from"]),
        to: safe_text(edge["to"]),
        condition: safe_condition(edge["condition"] || edge["predicate"]),
        fallback?: edge["fallback"] == true
      }
    end)
    |> Enum.sort_by(&{safe_sort_value(&1.from), safe_sort_value(&1.to), safe_sort_value(&1.id)})
  end

  defp edges(_compiled), do: []

  defp terminal_nodes(%{"nodes" => nodes, "execution" => execution}) when is_list(nodes) do
    terminal_ids = MapSet.new(list(get_in(execution, ["terminal_node_ids"])))

    nodes
    |> Enum.filter(fn node ->
      node["kind"] == "terminal" or MapSet.member?(terminal_ids, node["id"])
    end)
    |> Enum.map(fn node ->
      %{
        id: safe_text(node["id"]),
        type: safe_text(node["terminal_type"] || terminal_label(node, terminal_ids))
      }
    end)
    |> sort_by(:id)
  end

  defp terminal_nodes(%{"nodes" => nodes}) when is_list(nodes) do
    terminal_nodes(%{"nodes" => nodes, "execution" => %{}})
  end

  defp terminal_nodes(_compiled), do: []

  defp schemas(%{"schema_definitions" => schemas}, _sidecar) when is_list(schemas),
    do:
      schemas
      |> Enum.map(&schema/1)
      |> Enum.sort_by(&{safe_sort_value(&1.name), safe_sort_value(&1.version)})

  defp schemas(_compiled, %{"schema_definitions" => schemas}) when is_list(schemas),
    do:
      schemas
      |> Enum.map(&schema/1)
      |> Enum.sort_by(&{safe_sort_value(&1.name), safe_sort_value(&1.version)})

  defp schemas(_compiled, _sidecar), do: []

  defp schema(schema) do
    %{
      name: safe_text(schema["name"]),
      version: safe_text(schema["version"]),
      source: safe_text(schema["source"]),
      source_ref: safe_text(schema["source_ref"]),
      dialect: safe_text(schema["dialect"]),
      strict?: schema["strict"] == true,
      hash: safe_text(schema["hash"]),
      routeable_fields: safe_list(schema["routeable_fields"])
    }
  end

  defp prompts(%{"agents" => agents}) when is_list(agents) do
    agents
    |> Enum.flat_map(fn
      %{"custom_name" => agent_name, "prompt_refs" => refs} when is_list(refs) ->
        Enum.map(refs, &prompt(agent_name, &1))

      _agent ->
        []
    end)
    |> Enum.sort_by(
      &{safe_sort_value(&1.agent), safe_sort_value(&1.name), safe_sort_value(&1.version)}
    )
  end

  defp prompts(_sidecar), do: []

  defp prompt(agent_name, ref) do
    %{
      agent: safe_text(agent_name),
      name: safe_text(ref["name"]),
      version: safe_text(ref["version"]),
      source: safe_text(ref["source"]),
      hash: safe_text(ref["hash"])
    }
  end

  defp tool_grants(%{"tool_grants" => grants}, _sidecar) when is_list(grants),
    do: grants |> Enum.map(&tool_grant/1) |> sort_by(:id)

  defp tool_grants(_compiled, %{"tool_grants" => grants}) when is_list(grants),
    do: grants |> Enum.map(&tool_grant/1) |> sort_by(:id)

  defp tool_grants(_compiled, _sidecar), do: []

  defp tool_grant(grant) do
    tools = list(grant["tools"])

    %{
      id: safe_text(grant["id"]),
      side_effect_class: safe_text(grant["side_effect_class"]),
      approval_required: grant["approval_required"] == true,
      argument_policy: safe_text(grant["argument_policy"]),
      result_projection: safe_text(grant["result_projection"]),
      tools:
        tools
        |> Enum.map(fn tool ->
          %{
            name: safe_text(tool["name"]),
            schema_version: safe_text(tool["schema_version"]),
            schema_hash: safe_text(tool["schema_hash"]),
            source: safe_text(tool["source"])
          }
        end)
        |> sort_by(:name)
    }
  end

  defp policies(version, compiled, sidecar) do
    context_policy =
      version.context_memory_policy ||
        compiled["context_policy"] ||
        get_in(sidecar, ["policies", "context"]) ||
        %{}

    execution = compiled["execution"] || %{}
    sidecar_policies = sidecar["policies"] || %{}
    retrieval = context_policy["retrieval"] || %{}
    memory = context_policy["agent_memory"] || %{}
    recent_messages = context_policy["recent_messages"] || %{}
    organization_scope = context_policy["organization_scope"] || %{}
    manifest_projection = context_policy["manifest_projection"] || %{}
    workflow_state_projection = context_policy["workflow_state_projection"] || %{}
    hard_limits = execution["hard_limits"] || execution["limits"] || %{}
    retry = sidecar_policies["retry"] || version.retry_timeout_budget_policy || %{}
    audit = sidecar_policies["audit"] || %{}
    approval_items = items(version.approval_policy) ++ approval_items(sidecar)

    %{
      context_id: safe_text(context_policy["context_policy_ref"] || context_policy["id"]),
      prompt_content_visibility: safe_text(context_policy["prompt_content_visibility"]),
      retrieval_mode: safe_text(retrieval["mode"]),
      retrieval_scope: safe_text(retrieval["scope"]),
      retrieval_scope_source: safe_text(retrieval["scope_source"]),
      retrieval_trace_projection: safe_text(retrieval["trace_projection"]),
      top_k: safe_number(retrieval["top_k"]),
      live_facts: safe_text(retrieval["live_facts"]),
      tool_scope_intersection: truthy?(retrieval["tool_scope_intersection"]),
      organization_scope_mode: safe_text(organization_scope["mode"]),
      allow_artifact_tenant_ids: organization_scope["allow_artifact_tenant_ids"] == true,
      memory_mode: safe_text(memory["mode"]),
      memory_write_mode: safe_text(memory["write_mode"]),
      memory_read_layers: length(list(memory["read_layers"])),
      recent_messages_window: safe_text(recent_messages["window"]),
      recent_messages_max_messages: safe_number(recent_messages["max_messages"]),
      recent_messages_store_content: recent_messages["store_content"] == true,
      manifest_projection_id: safe_text(manifest_projection["id"]),
      manifest_include_count: length(list(manifest_projection["include"])),
      manifest_exclude_count: length(list(manifest_projection["exclude"])),
      workflow_state_projection_id: safe_text(workflow_state_projection["id"]),
      max_llm_attempts:
        safe_number(
          get_in(sidecar_policies, ["loop_limits", "max_llm_attempts_per_turn"]) ||
            hard_limits["max_llm_attempts_per_turn"]
        ),
      default_tool_rounds: safe_number(hard_limits["default_tool_rounds"]),
      max_tool_rounds:
        safe_number(
          get_in(sidecar_policies, ["loop_limits", "max_tool_rounds"]) ||
            hard_limits["max_tool_rounds"]
        ),
      max_planner_attempts: safe_number(hard_limits["max_planner_attempts"]),
      deadline_ms: safe_number(execution["deadline_ms"]),
      retry_strict_schema_budget: safe_text(retry["strict_schema_retry_budget"]),
      retry_ordered_route_fallback: retry["ordered_route_fallback"] == true,
      audit_prompt_storage_enabled: audit["store_raw_prompts"] == true,
      audit_message_storage_enabled: audit["store_raw_messages"] == true,
      audit_provider_payload_storage_enabled: audit["store_raw_provider_payloads"] == true,
      audit_tool_payload_storage_enabled: audit["store_raw_tool_payloads"] == true,
      approval_required_count: Enum.count(approval_items, &(&1["approval_required"] == true)),
      approval_blocked_count: Enum.count(approval_items, &(&1["phase_62_executable"] == false))
    }
  end

  defp validation_issues(%{"errors" => errors, "warnings" => warnings, "infos" => infos}) do
    (List.wrap(errors) ++ List.wrap(warnings) ++ List.wrap(infos))
    |> Enum.map(fn issue ->
      %{
        code: safe_text(issue["code"]),
        severity: safe_text(issue["severity"]),
        phase: safe_text(issue["phase"]),
        source: safe_text(get_in(issue, ["location", "source"])),
        path: safe_text(get_in(issue, ["location", "path"])),
        message: safe_text(issue["message"])
      }
    end)
    |> Enum.sort_by(
      &{safe_sort_value(&1.severity), safe_sort_value(&1.code), safe_sort_value(&1.path)}
    )
  end

  defp validation_issues(_report), do: []

  defp compiler(version, compiled) do
    compiler = compiled["compiler"] || %{}

    %{
      name: safe_text(version.compiler_name || compiler["name"]),
      version: safe_text(version.compiler_version || compiler["version"]),
      contract_version:
        safe_text(version.compiler_contract_version || compiler["contract_version"])
    }
  end

  defp source_manifest(version, compiled) do
    manifest = version.source_manifest || compiled["source_manifest"] || %{}

    %{
      mermaid_path: safe_text(manifest["mermaid_path"]),
      sidecar_path: safe_text(manifest["sidecar_path"]),
      workflow_key: safe_text(manifest["workflow_key"]),
      hash_status: safe_text(manifest["hash_status"] || version.hash_status),
      graph_hash: safe_text(manifest["graph_hash"] || version.graph_hash),
      sidecar_hash: safe_text(manifest["sidecar_hash"] || version.sidecar_hash),
      compiled_hash: safe_text(manifest["compiled_hash"] || version.compiled_hash)
    }
  end

  defp summary(version, compiled, sidecar) do
    report = version.validation_report_json || %{}

    %{
      node_count: length(list(compiled["nodes"])),
      edge_count: length(list(compiled["edges"])),
      agent_count: length(list(sidecar["agents"])),
      operation_count: length(list(sidecar["operations"])),
      schema_count: length(list(compiled["schema_definitions"] || sidecar["schema_definitions"])),
      tool_grant_count: length(list(compiled["tool_grants"] || sidecar["tool_grants"])),
      prompt_ref_count:
        sidecar
        |> agents()
        |> Enum.reduce(0, fn agent, count -> count + agent.prompt_count end),
      error_count: get_in(report, ["summary", "error_count"]) || length(list(report["errors"])),
      warning_count:
        get_in(report, ["summary", "warning_count"]) || length(list(report["warnings"])),
      info_count: get_in(report, ["summary", "info_count"]) || length(list(report["infos"]))
    }
  end

  defp approval_items(sidecar), do: items(get_in(sidecar, ["policies", "approval"]))

  defp items(%{"items" => items}) when is_list(items), do: items
  defp items(_value), do: []

  defp safe_condition(nil), do: "default"

  defp safe_condition(condition) when is_binary(condition), do: safe_text(condition)

  defp safe_condition(condition) do
    condition
    |> inspect(limit: 20, printable_limit: 200)
    |> safe_text()
  end

  defp terminal_label(node, terminal_ids) do
    if MapSet.member?(terminal_ids, node["id"]), do: "terminal", else: nil
  end

  defp safe_text(nil), do: nil

  defp safe_text(value) when is_binary(value) do
    if ArtifactSafety.safe?(value) do
      value
      |> String.replace(~r/[\r\n\t]+/, " ")
      |> String.slice(0, @max_inline_text)
    else
      @redacted
    end
  end

  defp safe_text(value) when is_atom(value), do: value |> Atom.to_string() |> safe_text()
  defp safe_text(value) when is_integer(value), do: Integer.to_string(value)
  defp safe_text(value) when is_boolean(value), do: to_string(value)
  defp safe_text(value), do: value |> inspect(limit: 10, printable_limit: 120) |> safe_text()

  defp safe_block_text(nil), do: nil

  defp safe_block_text(value) when is_binary(value) do
    if ArtifactSafety.safe?(value) do
      String.slice(value, 0, @max_block_text)
    else
      @redacted
    end
  end

  defp safe_block_text(value), do: safe_text(value)

  defp safe_list(value) when is_list(value) do
    value
    |> Enum.map(&safe_text/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.sort()
  end

  defp safe_list(_value), do: []

  defp safe_number(value) when is_integer(value), do: value
  defp safe_number(value) when is_float(value), do: value
  defp safe_number(_value), do: nil

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  defp truthy?(value), do: value in [true, "true", "1", 1, "on"]

  defp sort_by(values, key), do: Enum.sort_by(values, &safe_sort_value(Map.get(&1, key)))

  defp safe_sort_value(nil), do: ""
  defp safe_sort_value(value), do: to_string(value)
end
