defmodule AgenticAssistantPlatformVe.Assistant.Run do
  @moduledoc "Content-free accounting identity retained independently from conversation detail."
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "assistant_runs" do
    field :tenant_id, :integer
    field :session_public_id, :string
    field :turn_public_id, :string
    field :attempt, :integer
    field :config_hash, :string
    field :status, :string, default: "running"
    field :tool_rounds, :integer, default: 0
    field :tool_calls, :integer, default: 0
    field :completed_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(run, attrs) do
    run
    |> cast(attrs, [
      :tenant_id,
      :session_public_id,
      :turn_public_id,
      :attempt,
      :config_hash,
      :status,
      :tool_rounds,
      :tool_calls,
      :completed_at
    ])
    |> validate_required([
      :tenant_id,
      :session_public_id,
      :turn_public_id,
      :attempt,
      :config_hash,
      :status
    ])
    |> validate_format(:session_public_id, ~r/\Achat_sess_[A-Za-z0-9_-]{1,96}\z/)
    |> validate_format(:turn_public_id, ~r/\Achat_turn_[A-Za-z0-9_-]{1,96}\z/)
    |> validate_format(:config_hash, ~r/\A[a-f0-9]{64}\z/)
    |> validate_number(:attempt, greater_than: 0, less_than_or_equal_to: 1000)
    |> validate_number(:tool_rounds, greater_than_or_equal_to: 0, less_than_or_equal_to: 4)
    |> validate_number(:tool_calls, greater_than_or_equal_to: 0, less_than_or_equal_to: 20)
    |> validate_inclusion(:status, ~w(running completed failed cancelled ambiguous))
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint([:tenant_id, :turn_public_id, :attempt])
  end
end
