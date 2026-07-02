defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ValidationReport do
  @moduledoc """
  Builds safe validation reports for workflow-builder source bundles.

  Reports are JSON-serializable maps intended for persistence and later admin
  UI/API display. They never include raw prompt, message, provider, or tool
  payload values.
  """

  @schema_url "https://agentic-assistant-platform-ve.local/schemas/agentic-workflow-builder/validation-report.schema.json"
  @kind "agentic_workflow_validation_report"
  @max_text_length 500

  def build(workflow_key, source_bundle, issues, opts \\ []) do
    normalized_issues =
      issues
      |> List.wrap()
      |> Enum.map(&normalize_issue/1)

    normalized_issues =
      if Enum.any?(normalized_issues, &(&1["severity"] == "error")) do
        normalized_issues
      else
        [normalize_issue(source_bundle_valid_issue()) | normalized_issues]
      end

    errors = Enum.filter(normalized_issues, &(&1["severity"] == "error"))
    warnings = Enum.filter(normalized_issues, &(&1["severity"] == "warning"))
    infos = Enum.filter(normalized_issues, &(&1["severity"] == "info"))

    %{
      "$schema" => @schema_url,
      "kind" => @kind,
      "workflow_key" => safe_workflow_key(workflow_key),
      "source_bundle" => normalize_source_bundle(source_bundle, workflow_key),
      "valid" => errors == [],
      "summary" => %{
        "error_count" => length(errors),
        "warning_count" => length(warnings),
        "info_count" => length(infos),
        "validation_scope" => option(opts, :validation_scope, "source_bundle")
      },
      "errors" => errors,
      "warnings" => warnings,
      "infos" => infos
    }
  end

  defp normalize_issue(%{} = issue) do
    code = issue |> value(:code, "invalid_shape") |> to_string()
    severity = issue |> value(:severity, default_severity(code)) |> to_string()
    phase = issue |> value(:phase, default_phase(code)) |> to_string()
    source = issue |> value(:source, default_source(code)) |> to_string()
    path = issue |> value(:path, "#") |> safe_text()

    %{
      "code" => code,
      "severity" => severity,
      "phase" => phase,
      "location" => location(source, path, issue),
      "message" => default_message(code),
      "hint" => default_hint(code),
      "blocking" => issue |> value(:blocking, severity == "error") |> truthy?()
    }
  end

  defp normalize_issue(_issue), do: normalize_issue(%{code: "invalid_shape"})

  defp source_bundle_valid_issue do
    %{
      code: "source_bundle_valid",
      severity: "info",
      phase: "source_bundle",
      source: "workflow",
      path: "#",
      blocking: false
    }
  end

  defp location(source, path, issue) do
    %{"source" => source, "path" => path}
    |> maybe_put("edge_id", value(issue, :edge_id, nil))
    |> maybe_put("node_id", value(issue, :node_id, nil))
    |> maybe_put("agent_ref", value(issue, :agent_ref, nil))
    |> maybe_put("schema_ref", value(issue, :schema_ref, nil))
    |> maybe_put("tool_grant_ref", value(issue, :tool_grant_ref, nil))
    |> maybe_put("tool_name", value(issue, :tool_name, nil))
    |> maybe_put("side_effect_class", value(issue, :side_effect_class, nil))
    |> maybe_put("approval_required", value(issue, :approval_required, nil))
    |> maybe_put(
      "tool_authorization_status",
      value(issue, :tool_authorization_status, nil)
    )
    |> maybe_put("policy_ref", value(issue, :policy_ref, nil))
  end

  defp maybe_put(map, _key, nil), do: map

  defp maybe_put(map, key, value) when is_binary(value) and value != "",
    do: Map.put(map, key, value)

  defp maybe_put(map, key, value) when is_boolean(value),
    do: Map.put(map, key, value)

  defp maybe_put(map, _key, _value), do: map

  defp normalize_source_bundle(%{} = source_bundle, workflow_key) do
    workflow_key = safe_workflow_key(workflow_key)

    %{
      "mermaid_path" =>
        source_bundle
        |> value(:mermaid_path, "docs/diagrams/agentic-workflow-builder/#{workflow_key}.mmd")
        |> safe_text(),
      "sidecar_path" =>
        source_bundle
        |> value(
          :sidecar_path,
          "docs/fixtures/agentic-workflow-builder/#{workflow_key}.sidecar.json"
        )
        |> safe_text()
    }
    |> maybe_put(
      "compiled_example_path",
      value(
        source_bundle,
        :compiled_example_path,
        "docs/fixtures/agentic-workflow-builder/#{workflow_key}.compiled.example.json"
      )
    )
  end

  defp normalize_source_bundle(_source_bundle, workflow_key),
    do: normalize_source_bundle(%{}, workflow_key)

  defp default_severity("placeholder_hash_accepted"), do: "info"
  defp default_severity("source_bundle_valid"), do: "info"
  defp default_severity(_code), do: "error"

  defp default_phase("invalid_context_mapping"), do: "mapping"
  defp default_phase("invalid_edge_predicate"), do: "routing"
  defp default_phase("unknown_predicate_path"), do: "routing"
  defp default_phase("invalid_predicate_operator"), do: "routing"
  defp default_phase("invalid_predicate_value"), do: "routing"
  defp default_phase("invalid_schema_definition"), do: "schema"
  defp default_phase("unsupported_schema_keyword"), do: "schema"
  defp default_phase("schema_hash_mismatch"), do: "schema"
  defp default_phase("schema_ref_conflict"), do: "schema"
  defp default_phase("schema_ref_not_found"), do: "schema"
  defp default_phase("unsafe_schema_metadata"), do: "security"
  defp default_phase("unknown_tool_grant_ref"), do: "tools"
  defp default_phase("invalid_tool_grant"), do: "tools"
  defp default_phase("unknown_tool_ref"), do: "tools"
  defp default_phase("tool_schema_hash_mismatch"), do: "tools"
  defp default_phase("invalid_tool_argument_schema"), do: "tools"
  defp default_phase("tool_side_effect_class_mismatch"), do: "tools"
  defp default_phase("tool_approval_policy_required"), do: "approval"
  defp default_phase("tool_approval_missing"), do: "approval"
  defp default_phase("unauthorized_tool_call"), do: "authorization"
  defp default_phase("unsafe_tool_grant_metadata"), do: "security"
  defp default_phase("invalid_context_policy"), do: "context_policy"
  defp default_phase("unsafe_context_policy"), do: "security"
  defp default_phase("invalid_memory_read_policy"), do: "context_policy"
  defp default_phase("memory_write_not_executable"), do: "context_policy"
  defp default_phase("invalid_recent_messages_policy"), do: "context_policy"
  defp default_phase("invalid_compaction_policy"), do: "context_policy"
  defp default_phase("invalid_retrieval_policy"), do: "retrieval"
  defp default_phase("retrieval_scope_expansion_forbidden"), do: "security"
  defp default_phase("invalid_organization_scope_policy"), do: "retrieval"
  defp default_phase("unsafe_manifest_projection"), do: "security"
  defp default_phase("context_policy_ref_not_found"), do: "context_policy"
  defp default_phase("invalid_eval_gate_policy"), do: "eval_gate"
  defp default_phase("unknown_eval_suite_ref"), do: "eval_gate"
  defp default_phase("unsupported_eval_runner"), do: "eval_gate"
  defp default_phase("unsupported_eval_baseline_strategy"), do: "eval_gate"
  defp default_phase("unsupported_eval_failure_policy"), do: "eval_gate"
  defp default_phase("unsupported_eval_rollback_policy"), do: "eval_gate"
  defp default_phase("unsupported_eval_stale_report_policy"), do: "eval_gate"
  defp default_phase("unsupported_rollout_gate_mode"), do: "eval_gate"
  defp default_phase("unsafe_rollout_gate_metadata"), do: "security"
  defp default_phase("unsafe_kill_switch_metadata"), do: "security"
  defp default_phase("missing_required_eval_gate"), do: "eval_gate"
  defp default_phase("placeholder_hash_accepted"), do: "compiler"
  defp default_phase("source_bundle_valid"), do: "source_bundle"
  defp default_phase(_code), do: "source_bundle"

  defp default_source("invalid_context_mapping"), do: "compiled"
  defp default_source("invalid_edge_predicate"), do: "compiled"
  defp default_source("unknown_predicate_path"), do: "compiled"
  defp default_source("invalid_predicate_operator"), do: "compiled"
  defp default_source("invalid_predicate_value"), do: "compiled"
  defp default_source("invalid_schema_definition"), do: "schema"
  defp default_source("unsupported_schema_keyword"), do: "schema"
  defp default_source("schema_hash_mismatch"), do: "schema"
  defp default_source("schema_ref_conflict"), do: "schema"
  defp default_source("schema_ref_not_found"), do: "schema"
  defp default_source("unsafe_schema_metadata"), do: "workflow"
  defp default_source("unknown_tool_grant_ref"), do: "workflow"
  defp default_source("invalid_tool_grant"), do: "workflow"
  defp default_source("unknown_tool_ref"), do: "workflow"
  defp default_source("tool_schema_hash_mismatch"), do: "workflow"
  defp default_source("invalid_tool_argument_schema"), do: "workflow"
  defp default_source("tool_side_effect_class_mismatch"), do: "workflow"
  defp default_source("tool_approval_policy_required"), do: "workflow"
  defp default_source("tool_approval_missing"), do: "workflow"
  defp default_source("unauthorized_tool_call"), do: "workflow"
  defp default_source("unsafe_tool_grant_metadata"), do: "workflow"
  defp default_source("invalid_context_policy"), do: "workflow"
  defp default_source("unsafe_context_policy"), do: "workflow"
  defp default_source("invalid_memory_read_policy"), do: "workflow"
  defp default_source("memory_write_not_executable"), do: "workflow"
  defp default_source("invalid_recent_messages_policy"), do: "workflow"
  defp default_source("invalid_compaction_policy"), do: "workflow"
  defp default_source("invalid_retrieval_policy"), do: "workflow"
  defp default_source("retrieval_scope_expansion_forbidden"), do: "workflow"
  defp default_source("invalid_organization_scope_policy"), do: "workflow"
  defp default_source("unsafe_manifest_projection"), do: "workflow"
  defp default_source("context_policy_ref_not_found"), do: "workflow"
  defp default_source("invalid_eval_gate_policy"), do: "workflow"
  defp default_source("unknown_eval_suite_ref"), do: "workflow"
  defp default_source("unsupported_eval_runner"), do: "workflow"
  defp default_source("unsupported_eval_baseline_strategy"), do: "workflow"
  defp default_source("unsupported_eval_failure_policy"), do: "workflow"
  defp default_source("unsupported_eval_rollback_policy"), do: "workflow"
  defp default_source("unsupported_eval_stale_report_policy"), do: "workflow"
  defp default_source("unsupported_rollout_gate_mode"), do: "workflow"
  defp default_source("unsafe_rollout_gate_metadata"), do: "workflow"
  defp default_source("unsafe_kill_switch_metadata"), do: "workflow"
  defp default_source("missing_required_eval_gate"), do: "workflow"
  defp default_source("placeholder_hash_accepted"), do: "compiled"
  defp default_source("source_bundle_valid"), do: "workflow"
  defp default_source(_code), do: "workflow"

  defp default_message("invalid_context_mapping"), do: "Context mapping is invalid"
  defp default_message("invalid_edge_predicate"), do: "Edge predicate is invalid"
  defp default_message("unknown_predicate_path"), do: "Predicate path cannot be resolved"
  defp default_message("invalid_predicate_operator"), do: "Predicate operator is invalid"
  defp default_message("invalid_predicate_value"), do: "Predicate value is not allowed"
  defp default_message("invalid_schema_definition"), do: "Schema definition is invalid"
  defp default_message("unsupported_schema_keyword"), do: "Schema uses an unsupported keyword"
  defp default_message("schema_hash_mismatch"), do: "Schema hash does not match canonical schema"
  defp default_message("schema_ref_conflict"), do: "Schema refs conflict"
  defp default_message("schema_ref_not_found"), do: "Schema ref cannot be resolved"
  defp default_message("unsafe_schema_metadata"), do: "Workflow artifact contains unsafe metadata"
  defp default_message("unknown_tool_grant_ref"), do: "Tool grant ref cannot be resolved"
  defp default_message("invalid_tool_grant"), do: "Tool grant is invalid"
  defp default_message("unknown_tool_ref"), do: "Tool ref cannot be resolved"

  defp default_message("tool_schema_hash_mismatch"),
    do: "Tool schema hash does not match registry"

  defp default_message("invalid_tool_argument_schema"), do: "Tool argument schema is invalid"
  defp default_message("tool_side_effect_class_mismatch"), do: "Tool side-effect class is invalid"
  defp default_message("tool_approval_policy_required"), do: "Tool grant requires approval policy"
  defp default_message("tool_approval_missing"), do: "Required tool approval is missing"
  defp default_message("unauthorized_tool_call"), do: "Tool call is not authorized"
  defp default_message("unsafe_tool_grant_metadata"), do: "Tool grant contains unsafe metadata"
  defp default_message("invalid_context_policy"), do: "Context policy is invalid"
  defp default_message("unsafe_context_policy"), do: "Context policy contains unsafe metadata"
  defp default_message("invalid_memory_read_policy"), do: "Memory read policy is invalid"
  defp default_message("memory_write_not_executable"), do: "Memory write policy is not executable"
  defp default_message("invalid_recent_messages_policy"), do: "Recent messages policy is invalid"
  defp default_message("invalid_compaction_policy"), do: "Compaction policy is invalid"
  defp default_message("invalid_retrieval_policy"), do: "Retrieval policy is invalid"

  defp default_message("retrieval_scope_expansion_forbidden"),
    do: "Retrieval scope expansion is forbidden"

  defp default_message("invalid_organization_scope_policy"),
    do: "Organization scope policy is invalid"

  defp default_message("unsafe_manifest_projection"),
    do: "Manifest projection policy contains unsafe fields"

  defp default_message("context_policy_ref_not_found"),
    do: "Context policy ref cannot be resolved"

  defp default_message("invalid_eval_gate_policy"), do: "Eval gate policy is invalid"
  defp default_message("unknown_eval_suite_ref"), do: "Eval suite ref cannot be resolved"
  defp default_message("unsupported_eval_runner"), do: "Eval runner is not supported"

  defp default_message("unsupported_eval_baseline_strategy"),
    do: "Eval baseline strategy is not supported"

  defp default_message("unsupported_eval_failure_policy"),
    do: "Eval failure policy is not supported"

  defp default_message("unsupported_eval_rollback_policy"),
    do: "Eval rollback policy is not supported"

  defp default_message("unsupported_eval_stale_report_policy"),
    do: "Eval stale report policy is not supported"

  defp default_message("unsupported_rollout_gate_mode"),
    do: "Rollout gate mode is not supported"

  defp default_message("unsafe_rollout_gate_metadata"),
    do: "Rollout gate metadata contains unsafe data"

  defp default_message("unsafe_kill_switch_metadata"),
    do: "Kill switch metadata contains unsafe data"

  defp default_message("missing_required_eval_gate"),
    do: "Required eval gate is missing"

  defp default_message("placeholder_hash_accepted"), do: "Placeholder hash was accepted"
  defp default_message("source_bundle_valid"), do: "Source bundle is schema-routable"
  defp default_message(_code), do: "Workflow validation failed"

  defp default_hint("invalid_context_mapping"),
    do: "Check the producer path, consumer node, expected type, and audit projection."

  defp default_hint("schema_ref_not_found"),
    do: "Add a schema definition or update the json agent schema_ref."

  defp default_hint("unsafe_schema_metadata"),
    do: "Remove raw prompts, messages, provider payloads, tool payloads, credentials, or tokens."

  defp default_hint("unknown_tool_grant_ref"),
    do: "Add a matching tool grant or update the tools agent and operation refs."

  defp default_hint("unknown_tool_ref"),
    do: "Use an app-managed registry tool or remove the tool from the grant."

  defp default_hint("tool_approval_missing"),
    do: "Provide server-owned approval state or block the tool call."

  defp default_hint("unauthorized_tool_call"),
    do: "Authorize the tool against the compiled workflow grant before execution."

  defp default_hint("unsafe_tool_grant_metadata"),
    do: "Remove raw tool args, raw tool results, credentials, tokens, or authorization data."

  defp default_hint("invalid_context_policy"),
    do: "Use the Phase 63 context policy contract and keep prompt visibility metadata-only."

  defp default_hint("unsafe_context_policy"),
    do:
      "Remove raw prompts, messages, transcripts, provider payloads, tool payloads, credentials, tokens, authorization data, or hidden reasoning."

  defp default_hint("memory_write_not_executable"),
    do: "Keep durable memory writes on the completed-safe-turn AgentMemory path."

  defp default_hint("retrieval_scope_expansion_forbidden"),
    do: "Derive retrieval tenants from trusted runtime scope and active knowledge scopes only."

  defp default_hint("unsafe_manifest_projection"),
    do: "Project safe refs, hashes, counts, status labels, and trace ids only."

  defp default_hint("context_policy_ref_not_found"),
    do: "Use a policy_ref that matches the declared context policy id."

  defp default_hint("source_bundle_valid"),
    do: "The bundle is ready for later compiler/runtime validation phases."

  defp default_hint(_code), do: "Fix the referenced workflow-builder contract field."

  defp value(map, key, default) do
    Map.get(map, key, Map.get(map, to_string(key), default))
  end

  defp option(opts, key, default) do
    case List.keyfind(opts, key, 0) || List.keyfind(opts, to_string(key), 0) do
      {_key, value} -> value
      nil -> default
    end
  end

  defp safe_workflow_key(value) when is_binary(value) do
    value = String.trim(value)

    if Regex.match?(~r/^[a-z][a-z0-9_]*$/, value) do
      value
    else
      "planned_tool_answer"
    end
  end

  defp safe_workflow_key(_value), do: "planned_tool_answer"

  defp safe_text(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.slice(0, @max_text_length)
  end

  defp safe_text(value) when is_atom(value), do: value |> Atom.to_string() |> safe_text()
  defp safe_text(_value), do: "#"

  defp truthy?(value) when is_boolean(value), do: value
  defp truthy?(_value), do: false
end
