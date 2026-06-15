defmodule AgenticAssistantPlatformVe.AgentMemory.SessionSummary do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgentMemory.ChangesetHelpers
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.Chat.Session, as: ChatSession
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @summary_types ~w(short long current_state)
  @statuses ~w(current superseded failed)
  @privacy_classes ~w(redacted_message safe_metadata derived)

  schema "agent_memory_session_summaries" do
    field :summary_type, :string
    field :status, :string, default: "current"
    field :content_redacted, :string
    field :content_hash, :binary
    field :summary_token_estimate, :integer, default: 0
    field :source_start_sequence, :integer
    field :source_end_sequence, :integer
    field :source_message_ids, {:array, :integer}, default: []
    field :source_event_ids, {:array, :integer}, default: []
    field :privacy_class, :string, default: "derived"
    field :retention_policy, :string
    field :expires_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :memory_session, MemorySession, foreign_key: :agent_memory_session_id
    belongs_to :chat_session, ChatSession
    belongs_to :reasoning_attempt, ReasoningAttempt

    timestamps(type: :utc_datetime)
  end

  def summary_types, do: @summary_types
  def statuses, do: @statuses

  def changeset(summary, attrs) do
    summary
    |> cast(attrs, [
      :tenant_id,
      :agent_memory_session_id,
      :chat_session_id,
      :reasoning_attempt_id,
      :summary_type,
      :status,
      :content_redacted,
      :content_hash,
      :summary_token_estimate,
      :source_start_sequence,
      :source_end_sequence,
      :source_message_ids,
      :source_event_ids,
      :privacy_class,
      :retention_policy,
      :expires_at,
      :metadata
    ])
    |> ChangesetHelpers.put_content_hash(:content_redacted)
    |> validate_required([
      :tenant_id,
      :agent_memory_session_id,
      :chat_session_id,
      :summary_type,
      :status,
      :content_redacted,
      :content_hash,
      :summary_token_estimate,
      :privacy_class
    ])
    |> ChangesetHelpers.validate_retention_policy()
    |> validate_length(:content_redacted, min: 1, max: 8_000)
    |> validate_inclusion(:summary_type, @summary_types)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:privacy_class, @privacy_classes)
    |> validate_number(:summary_token_estimate, greater_than_or_equal_to: 0)
    |> ChangesetHelpers.validate_binary_hash(:content_hash)
    |> ChangesetHelpers.validate_metadata_map([:metadata])
    |> ChangesetHelpers.validate_integer_list([:source_message_ids, :source_event_ids])
    |> ChangesetHelpers.validate_source_range()
    |> ChangesetHelpers.validate_source_reference()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:agent_memory_session_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:reasoning_attempt_id)
    |> unique_constraint([:tenant_id, :chat_session_id, :summary_type, :source_end_sequence],
      name: :agent_memory_session_summaries_source_index
    )
    |> check_constraint(:summary_type, name: :am_session_summaries_type_check)
    |> check_constraint(:status, name: :am_session_summaries_status_check)
    |> check_constraint(:summary_token_estimate, name: :am_session_summaries_tokens_check)
    |> check_constraint(:privacy_class, name: :am_session_summaries_privacy_check)
    |> check_constraint(:source_start_sequence, name: :am_session_summaries_range_check)
  end
end
