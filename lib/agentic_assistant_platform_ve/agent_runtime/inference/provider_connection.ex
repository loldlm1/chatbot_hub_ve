defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderConnection do
  @moduledoc false
  use Ecto.Schema

  schema "agent_provider_connections" do
    field :tenant_id, :integer
    field :organization_id, :integer
    field :provider, :string
    field :auth_mode, :string
    field :encrypted_credentials, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :status, :string, default: "pending_proof"
    field :auth_version, :integer, default: 1
    field :subject_digest, :binary, redact: true
    field :catalog, :map, default: %{}
    field :selections, :map, default: %{}
    field :proofs, :map, default: %{}
    field :expires_at, :utc_datetime
    field :refresh_lease, Ecto.UUID
    field :refresh_until, :utc_datetime_usec
    timestamps(type: :utc_datetime)
  end
end
