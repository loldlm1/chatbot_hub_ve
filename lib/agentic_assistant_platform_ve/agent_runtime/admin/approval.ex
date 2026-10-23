defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Approval do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "agent_tool_approvals" do
    field :run_id, Ecto.UUID
    field :session_id, Ecto.UUID
    field :operation_id, Ecto.UUID
    field :interrupt_id, :string
    field :tool_call_id, :string
    field :manifest_digest, :string
    field :authority_digest, :string
    field :action_digest, :string
    field :decision_digest, :binary, redact: true
    field :encrypted_payload, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :encrypted_native_nonce, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :status, :string, default: "pending"
    field :expires_at, :utc_datetime_usec
    field :content_expires_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end
end
