defmodule AgenticAssistantPlatformVe.Assistant.RunRequest do
  @moduledoc "One reserved wire attempt and its explicit provider-reported facts; null is unknown."
  use Ecto.Schema
  import Ecto.Changeset
  @primary_key {:id, :binary_id, autogenerate: true}
  schema "assistant_run_requests" do
    field :run_id, :binary_id
    field :tenant_id, :integer
    field :ordinal, :integer
    field :connection_id, :binary_id
    field :provider, :string
    field :model, :string
    field :actual_model, :string
    field :purpose, :string
    field :status, :string, default: "reserved"
    field :reason, :string
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :total_tokens, :integer
    field :cached_tokens, :integer
    field :reasoning_tokens, :integer
    field :provider_cost, :decimal
    field :cost_currency, :string
    field :dispatched_at, :utc_datetime_usec
    field :completed_at, :utc_datetime_usec
    field :duration_ms, :integer
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(request, attrs) do
    request
    |> cast(attrs, __schema__(:fields) -- [:id, :inserted_at, :updated_at])
    |> validate_required([
      :run_id,
      :tenant_id,
      :ordinal,
      :connection_id,
      :provider,
      :model,
      :purpose,
      :status
    ])
    |> validate_number(:ordinal, greater_than: 0, less_than_or_equal_to: 8)
    |> validate_format(:model, ~r/\A[A-Za-z0-9][A-Za-z0-9._:\/-]{0,159}\z/)
    |> validate_format(:actual_model, ~r/\A[A-Za-z0-9][A-Za-z0-9._:\/-]{0,159}\z/)
    |> validate_inclusion(:provider, ~w(openai openai_codex openrouter))
    |> validate_inclusion(:purpose, ~w(answer summary))
    |> validate_inclusion(:status, ~w(reserved dispatched completed failed cancelled ambiguous))
    |> validate_inclusion(
      :reason,
      ~w(provider_unavailable provider_timeout rate_limited provider_cooldown output_limit cancelled forbidden request_limit accounting_unavailable invalid_provider_response tenant_inactive deadline_exceeded provider_authentication_failed capacity_limited request_already_sent invalid_scope not_found invalid_request tool_round_limit tool_call_limit invalid_tool_call tool_unavailable context_limit summary_unavailable ambiguous_send worker_lost event_unavailable stale_attempt stale_conversation session_expired session_closed)
    )
    |> foreign_key_constraint(:run_id)
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint([:run_id, :ordinal])
  end
end
