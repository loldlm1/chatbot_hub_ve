defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.StaffSession do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "agent_admin_sessions" do
    field :tenant_id, :integer
    field :integration_id, Ecto.UUID
    field :integration_version, :integer
    field :actor_id, :string
    field :store_id, :string
    field :delegation_id, Ecto.UUID
    field :token_digest, :binary, redact: true
    field :bootstrap_digest, :binary, redact: true
    field :encrypted_grant, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :permissions, {:array, :string}, default: []
    field :authority_digest, :string
    field :trace_access, :boolean, default: false
    field :status, :string, default: "pending"
    field :expires_at, :utc_datetime_usec
    field :grant_expires_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end
end
