defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow do
  @moduledoc """
  Runtime-safe compiled workflow contract.

  This struct stores executable graph metadata only. It must not contain raw
  prompts, customer messages, provider payloads, tool payloads, credentials,
  token digests, authorization headers, or hidden reasoning.
  """

  @enforce_keys [
    :workflow_key,
    :compiler,
    :source_manifest,
    :start_node_id,
    :terminal_node_ids,
    :hard_limits,
    :nodes,
    :edges,
    :node_index,
    :schema_definitions,
    :tool_grants,
    :tool_grant_index,
    :context_policy,
    :memory_policy,
    :retrieval_policy,
    :manifest_projection_policy,
    :context_mappings,
    :audit_projection
  ]
  defstruct [
    :workflow_key,
    :compiler,
    :source_manifest,
    :start_node_id,
    :terminal_node_ids,
    :hard_limits,
    :nodes,
    :edges,
    :node_index,
    :schema_definitions,
    :tool_grants,
    :tool_grant_index,
    :context_policy,
    :memory_policy,
    :retrieval_policy,
    :manifest_projection_policy,
    :context_mappings,
    :audit_projection
  ]

  @type t :: %__MODULE__{}
end
