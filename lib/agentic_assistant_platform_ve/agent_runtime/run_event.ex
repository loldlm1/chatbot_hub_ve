defmodule AgenticAssistantPlatformVe.AgentRuntime.RunEvent do
  @moduledoc false
  use Ecto.Schema

  schema "agent_run_events" do
    field :run_id, Ecto.UUID
    field :sequence, :integer
    field :kind, :string
    field :data, :map, default: %{}, redact: true
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
