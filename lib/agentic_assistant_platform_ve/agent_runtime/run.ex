defmodule AgenticAssistantPlatformVe.AgentRuntime.Run do
  @moduledoc "Durable execution ownership; contains no credentials or conversation content."
  use Ecto.Schema

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "agent_runs" do
    field :root_id, Ecto.UUID
    field :parent_id, Ecto.UUID
    field :tenant_id, :integer
    field :organization_id, :integer
    field :chat_session_id, :integer
    field :admin_session_id, Ecto.UUID
    field :admin_conversation_id, Ecto.UUID
    field :admin_manifest_digest, :string
    field :content_expires_at, :utc_datetime_usec, read_after_writes: true
    field :commerce_store_id, :string
    field :commerce_issuer, :string
    field :chat_turn_id, :integer
    field :turn_generation, :integer
    field :conversation_key, :string
    field :profile, :string
    field :profile_version, :integer, default: 1
    field :purpose, :string, default: "chat"
    field :selected_provider, :string
    field :status, :string, default: "queued"
    field :fence, :integer, default: 0
    field :lease_token, Ecto.UUID, redact: true
    field :lease_until, :utc_datetime_usec
    field :queued_until, :utc_datetime_usec
    field :active_until, :utc_datetime_usec
    field :approval_until, :utc_datetime_usec
    field :remaining_active_ms, :integer
    field :event_sequence, :integer, default: 0
    field :provider_calls, :integer, default: 0
    field :tool_calls, :integer, default: 0
    field :child_count, :integer, default: 0
    field :terminal_reason, :string
    timestamps(type: :utc_datetime_usec)
  end
end
