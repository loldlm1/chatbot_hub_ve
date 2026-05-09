defmodule ChatbotHubVe.Chat.SessionSummary do
  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Tenants.Tenant

  @statuses ~w(current superseded failed)
  @reasons ~w(scheduled forced manual repair local_fallback)

  schema "chat_session_summaries" do
    field :status, :string, default: "current"
    field :reason, :string
    field :summary_text_redacted, :string
    field :source_message_count, :integer, default: 0
    field :source_token_estimate, :integer, default: 0
    field :summary_token_estimate, :integer, default: 0
    field :source_start_sequence, :integer
    field :source_end_sequence, :integer
    field :source_started_at, :utc_datetime
    field :source_ended_at, :utc_datetime
    field :provider, :string
    field :model, :string
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :session, Session, foreign_key: :chat_session_id

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def reasons, do: @reasons

  def create_changeset(summary, attrs) do
    summary
    |> cast(attrs, [
      :tenant_id,
      :chat_session_id,
      :status,
      :reason,
      :summary_text_redacted,
      :source_message_count,
      :source_token_estimate,
      :summary_token_estimate,
      :source_start_sequence,
      :source_end_sequence,
      :source_started_at,
      :source_ended_at,
      :provider,
      :model,
      :metadata
    ])
    |> validate_required([
      :tenant_id,
      :chat_session_id,
      :status,
      :reason,
      :summary_text_redacted,
      :source_message_count,
      :source_token_estimate,
      :summary_token_estimate,
      :provider,
      :model
    ])
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:reason, @reasons)
    |> validate_length(:summary_text_redacted, min: 1, max: 20_000)
    |> validate_length(:provider, min: 1, max: 120)
    |> validate_length(:model, min: 1, max: 160)
    |> validate_number(:source_message_count, greater_than_or_equal_to: 0)
    |> validate_number(:source_token_estimate, greater_than_or_equal_to: 0)
    |> validate_number(:summary_token_estimate, greater_than_or_equal_to: 0)
    |> validate_number(:source_start_sequence, greater_than: 0)
    |> validate_number(:source_end_sequence, greater_than: 0)
    |> validate_source_sequence_order()
    |> validate_metadata_map()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> unique_constraint(:chat_session_id, name: :chat_session_summaries_current_unique_index)
    |> check_constraint(:status, name: :chat_session_summaries_status_check)
    |> check_constraint(:reason, name: :chat_session_summaries_reason_check)
    |> check_constraint(:source_message_count,
      name: :chat_session_summaries_source_message_count_nonnegative_check
    )
    |> check_constraint(:source_token_estimate,
      name: :chat_session_summaries_source_token_estimate_nonnegative_check
    )
    |> check_constraint(:summary_token_estimate,
      name: :chat_session_summaries_summary_token_estimate_nonnegative_check
    )
    |> check_constraint(:source_start_sequence,
      name: :chat_session_summaries_source_sequence_order_check
    )
  end

  def status_changeset(summary, status) do
    summary
    |> cast(%{status: status}, [:status])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
    |> check_constraint(:status, name: :chat_session_summaries_status_check)
  end

  defp validate_source_sequence_order(changeset) do
    start_sequence = get_field(changeset, :source_start_sequence)
    end_sequence = get_field(changeset, :source_end_sequence)

    if is_integer(start_sequence) and is_integer(end_sequence) and start_sequence > end_sequence do
      add_error(changeset, :source_start_sequence, "must be before source_end_sequence")
    else
      changeset
    end
  end

  defp validate_metadata_map(changeset) do
    validate_change(changeset, :metadata, fn :metadata, value ->
      if is_map(value), do: [], else: [metadata: "must be a map"]
    end)
  end
end
