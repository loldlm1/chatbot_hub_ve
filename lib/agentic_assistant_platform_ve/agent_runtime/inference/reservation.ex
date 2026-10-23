defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Reservation do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:dispatch_id, Ecto.UUID, autogenerate: false}
  schema "agent_fallback_reservations" do
    field :bucket_id, :integer
    field :reserved_micros, :integer
    field :actual_micros, :integer
    field :status, :string, default: "held"
    field :encrypted_credentials, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :pricing, :map, redact: true
    timestamps(type: :utc_datetime_usec)
  end
end
