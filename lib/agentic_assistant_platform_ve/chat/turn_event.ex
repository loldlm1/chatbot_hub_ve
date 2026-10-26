defmodule AgenticAssistantPlatformVe.Chat.TurnEvent do
  @moduledoc "Bounded, redacted transport detail; PostgreSQL is the replay authority."
  use Ecto.Schema
  import Ecto.Changeset

  schema "chat_turn_events" do
    field :tenant_id, :integer
    field :chat_session_id, :integer
    field :chat_turn_id, :integer
    field :attempt, :integer
    field :generation, :integer
    field :type, :string
    field :terminal, :boolean
    field :payload, :map, redact: true
    field :retention_until, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(attrs) do
    %__MODULE__{}
    |> cast(attrs, [
      :tenant_id,
      :chat_session_id,
      :chat_turn_id,
      :attempt,
      :generation,
      :type,
      :terminal,
      :payload,
      :retention_until
    ])
    |> foreign_key_constraint(:chat_session_id, name: :chat_turn_events_session_owner)
    |> foreign_key_constraint(:chat_turn_id, name: :chat_turn_events_turn_owner)
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint(:attempt, name: :chat_turn_events_one_terminal)
    |> check_constraint(:type, name: :chat_turn_events_type)
    |> check_constraint(:payload, name: :chat_turn_events_bounds)
  end
end
