defmodule AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgentMemory.ChangesetHelpers
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.Chat.Session, as: ChatSession
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @attempt_types ~w(memory_derivation memory_validation summary context_assembly consolidation dream)
  @statuses ~w(started succeeded failed skipped)

  schema "agent_memory_reasoning_attempts" do
    field :attempt_type, :string
    field :status, :string, default: "started"
    field :provider, :string
    field :model, :string
    field :schema_name, :string
    field :schema_version, :integer
    field :schema_hash, :binary
    field :input_hash, :binary
    field :output_hash, :binary
    field :sanitized_output, :map, default: %{}
    field :source_start_sequence, :integer
    field :source_end_sequence, :integer
    field :source_message_ids, {:array, :integer}, default: []
    field :source_event_ids, {:array, :integer}, default: []
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :latency_ms, :integer
    field :error_type, :string
    field :error_message, :string
    field :retention_policy, :string
    field :expires_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :memory_session, MemorySession, foreign_key: :agent_memory_session_id
    belongs_to :chat_session, ChatSession
    field :agent_run_id, Ecto.UUID
    field :agent_invocation_id, Ecto.UUID

    timestamps(type: :utc_datetime)
  end

  def attempt_types, do: @attempt_types
  def statuses, do: @statuses

  def changeset(attempt, attrs) do
    attempt
    |> cast(attrs, [
      :tenant_id,
      :agent_memory_session_id,
      :chat_session_id,
      :agent_run_id,
      :agent_invocation_id,
      :attempt_type,
      :status,
      :provider,
      :model,
      :schema_name,
      :schema_version,
      :schema_hash,
      :input_hash,
      :output_hash,
      :sanitized_output,
      :source_start_sequence,
      :source_end_sequence,
      :source_message_ids,
      :source_event_ids,
      :input_tokens,
      :output_tokens,
      :latency_ms,
      :error_type,
      :error_message,
      :retention_policy,
      :expires_at,
      :metadata
    ])
    |> validate_required([
      :tenant_id,
      :agent_memory_session_id,
      :chat_session_id,
      :attempt_type,
      :status,
      :schema_name,
      :schema_version,
      :expires_at
    ])
    |> ChangesetHelpers.validate_retention_policy()
    |> validate_inclusion(:attempt_type, @attempt_types)
    |> validate_inclusion(:status, @statuses)
    |> validate_length(:provider, max: 80)
    |> validate_length(:model, max: 160)
    |> validate_length(:schema_name, min: 1, max: 120)
    |> validate_number(:schema_version, greater_than: 0)
    |> validate_number(:input_tokens, greater_than_or_equal_to: 0)
    |> validate_number(:output_tokens, greater_than_or_equal_to: 0)
    |> validate_number(:latency_ms, greater_than_or_equal_to: 0)
    |> validate_length(:error_type, max: 80)
    |> validate_length(:error_message, max: 500)
    |> ChangesetHelpers.validate_binary_hash(:schema_hash)
    |> ChangesetHelpers.validate_binary_hash(:input_hash)
    |> ChangesetHelpers.validate_binary_hash(:output_hash)
    |> ChangesetHelpers.validate_metadata_map([:sanitized_output, :metadata])
    |> ChangesetHelpers.validate_integer_list([:source_message_ids, :source_event_ids])
    |> ChangesetHelpers.validate_source_range()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:agent_memory_session_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:agent_run_id)
    |> unique_constraint([:agent_run_id, :attempt_type],
      name: :agent_memory_reasoning_run_phase_index
    )
    |> unique_constraint(:agent_invocation_id)
    |> check_constraint(:attempt_type, name: :am_reasoning_attempts_type_check)
    |> check_constraint(:status, name: :am_reasoning_attempts_status_check)
    |> check_constraint(:schema_version, name: :am_reasoning_schema_version_check)
    |> check_constraint(:source_start_sequence, name: :am_reasoning_source_range_check)
  end
end
