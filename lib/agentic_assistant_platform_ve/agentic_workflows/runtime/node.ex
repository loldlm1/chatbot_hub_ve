defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Node do
  @moduledoc """
  Runtime-safe workflow node metadata.
  """

  @enforce_keys [:id, :kind]
  defstruct [
    :id,
    :kind,
    :terminal_type,
    :operation_type,
    :policy_ref,
    :side_effect_class,
    :agent_ref,
    :agent_type,
    :stage,
    :schema_ref,
    :tool_grant_ref,
    :allowed_next_actions_source
  ]
end
