defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.OAuthAttempt do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "agent_admin_oauth_attempts" do
    field :session_id, Ecto.UUID
    field :state_digest, :binary, redact: true
    field :encrypted_verifier, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :status, :string, default: "pending"
    field :expires_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end
end
