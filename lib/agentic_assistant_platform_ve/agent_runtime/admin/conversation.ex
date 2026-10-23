defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Conversation do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "agent_admin_conversations" do
    field :tenant_id, :integer
    field :session_id, Ecto.UUID
    field :status, :string, default: "active"
    timestamps(type: :utc_datetime_usec)
  end
end
