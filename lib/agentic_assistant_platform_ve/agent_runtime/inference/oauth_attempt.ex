defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthAttempt do
  @moduledoc false
  use Ecto.Schema

  schema "agent_oauth_attempts" do
    field :owner_id, :integer
    field :session_id, :integer
    field :tenant_id, :integer
    field :organization_id, :integer
    field :connection_id, :integer
    field :connection_version, :integer
    field :state_digest, :binary, redact: true
    field :encrypted_payload, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :status, :string, default: "pending"
    field :expires_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
