defmodule AgenticAssistantPlatformVe.AgentMemory.Observation do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgentMemory.ChangesetHelpers
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Peer
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.Chat.Session, as: ChatSession
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @levels ~w(explicit deductive inductive contradiction commitment negative_finding)
  @statuses ~w(candidate accepted rejected superseded)
  @confidences ~w(low medium high certain)
  @privacy_classes ~w(redacted_message safe_metadata derived)

  schema "agent_memory_observations" do
    field :level, :string
    field :status, :string, default: "candidate"
    field :content, :string
    field :content_hash, :binary
    field :confidence, :string, default: "medium"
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
    belongs_to :observer_peer, Peer
    belongs_to :observed_peer, Peer
    belongs_to :source_event, Event

    timestamps(type: :utc_datetime)
  end

  def levels, do: @levels
  def statuses, do: @statuses
  def confidences, do: @confidences

  def changeset(observation, attrs) do
    observation
    |> cast(attrs, [
      :tenant_id,
      :agent_memory_session_id,
      :chat_session_id,
      :observer_peer_id,
      :observed_peer_id,
      :source_event_id,
      :level,
      :status,
      :content,
      :content_hash,
      :confidence,
      :source_start_sequence,
      :source_end_sequence,
      :source_message_ids,
      :source_event_ids,
      :privacy_class,
      :retention_policy,
      :expires_at,
      :metadata
    ])
    |> ChangesetHelpers.put_content_hash(:content)
    |> validate_required([
      :tenant_id,
      :agent_memory_session_id,
      :chat_session_id,
      :level,
      :status,
      :content,
      :content_hash,
      :confidence,
      :privacy_class
    ])
    |> ChangesetHelpers.validate_retention_policy()
    |> validate_length(:content, min: 1, max: 2_000)
    |> validate_inclusion(:level, @levels)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:confidence, @confidences)
    |> validate_inclusion(:privacy_class, @privacy_classes)
    |> ChangesetHelpers.validate_binary_hash(:content_hash)
    |> ChangesetHelpers.validate_metadata_map([:metadata])
    |> ChangesetHelpers.validate_integer_list([:source_message_ids, :source_event_ids])
    |> ChangesetHelpers.validate_source_range()
    |> ChangesetHelpers.validate_source_reference()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:agent_memory_session_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:observer_peer_id)
    |> foreign_key_constraint(:observed_peer_id)
    |> foreign_key_constraint(:source_event_id)
    |> unique_constraint(
      [
        :tenant_id,
        :chat_session_id,
        :level,
        :content_hash,
        :source_start_sequence,
        :source_end_sequence
      ],
      name: :agent_memory_observations_source_dedupe_index
    )
    |> check_constraint(:level, name: :agent_memory_observations_level_check)
    |> check_constraint(:status, name: :agent_memory_observations_status_check)
    |> check_constraint(:confidence, name: :agent_memory_observations_confidence_check)
    |> check_constraint(:privacy_class, name: :am_observations_privacy_class_check)
    |> check_constraint(:source_start_sequence, name: :am_observations_source_range_check)
  end
end
