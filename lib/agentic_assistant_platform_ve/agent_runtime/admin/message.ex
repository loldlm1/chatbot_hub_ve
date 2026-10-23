defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Message do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "agent_admin_messages" do
    field :conversation_id, Ecto.UUID
    field :run_id, Ecto.UUID
    field :role, :string
    field :encrypted_content, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :content_expires_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
