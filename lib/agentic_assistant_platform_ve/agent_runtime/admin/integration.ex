defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Integration do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: true}
  @type t :: %__MODULE__{}
  schema "agent_admin_integrations" do
    field :tenant_id, :integer
    field :binding_id, Ecto.UUID
    field :issuer, :string
    field :audience, :string
    field :store_id, :string
    field :client_id, :string
    field :key_id, :string
    field :public_key, :string
    field :encrypted_token, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :version, :integer, default: 1
    field :status, :string, default: "active"
    timestamps(type: :utc_datetime_usec)
  end
end
