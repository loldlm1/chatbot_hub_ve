defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Effect do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "agent_tool_effects" do
    field :root_id, Ecto.UUID
    field :run_id, Ecto.UUID
    field :approval_id, Ecto.UUID
    field :operation_id, Ecto.UUID
    field :action_digest, :string
    field :status, :string, default: "dispatching"
    field :evidence_source, :string
    timestamps(type: :utc_datetime_usec)
  end
end
