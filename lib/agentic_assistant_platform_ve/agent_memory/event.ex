defmodule AgenticAssistantPlatformVe.AgentMemory.Event do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgentMemory.ChangesetHelpers
  alias AgenticAssistantPlatformVe.AgentMemory.Peer
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session, as: ChatSession
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @event_types ~w(user_message assistant_message tool_result negative_finding system_event summary_input)
  @roles ~w(user assistant system tool)
  @privacy_classes ~w(redacted_message safe_metadata derived)

  schema "agent_memory_events" do
    field :event_key, :string
    field :event_type, :string
    field :role, :string
    field :content_redacted, :string
    field :content_hash, :binary
    field :source_start_sequence, :integer
    field :source_end_sequence, :integer
    field :source_message_ids, {:array, :integer}, default: []
    field :payload, :map, default: %{}
    field :privacy_class, :string
    field :retention_policy, :string
    field :expires_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :memory_session, MemorySession, foreign_key: :agent_memory_session_id
    belongs_to :peer, Peer, foreign_key: :agent_memory_peer_id
    belongs_to :chat_session, ChatSession
    belongs_to :chat_turn, Turn
    belongs_to :source_message, Message

    timestamps(type: :utc_datetime)
  end

  def event_types, do: @event_types
  def roles, do: @roles
  def privacy_classes, do: @privacy_classes

  def changeset(event, attrs) do
    event
    |> cast(attrs, [
      :tenant_id,
      :agent_memory_session_id,
      :agent_memory_peer_id,
      :chat_session_id,
      :chat_turn_id,
      :source_message_id,
      :event_key,
      :event_type,
      :role,
      :content_redacted,
      :content_hash,
      :source_start_sequence,
      :source_end_sequence,
      :source_message_ids,
      :payload,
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
      :event_key,
      :event_type,
      :role,
      :privacy_class,
      :expires_at
    ])
    |> ChangesetHelpers.validate_retention_policy()
    |> validate_length(:event_key, min: 1, max: 160)
    |> validate_length(:content_redacted, max: 2_000)
    |> validate_inclusion(:event_type, @event_types)
    |> validate_inclusion(:role, @roles)
    |> validate_inclusion(:privacy_class, @privacy_classes)
    |> ChangesetHelpers.validate_binary_hash(:content_hash)
    |> ChangesetHelpers.validate_metadata_map([:payload, :metadata])
    |> ChangesetHelpers.validate_integer_list([:source_message_ids])
    |> ChangesetHelpers.validate_source_range()
    |> ChangesetHelpers.validate_source_reference(event_fields: [])
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:agent_memory_session_id)
    |> foreign_key_constraint(:agent_memory_peer_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:chat_turn_id)
    |> foreign_key_constraint(:source_message_id)
    |> unique_constraint([:tenant_id, :event_key],
      name: :agent_memory_events_tenant_event_key_index
    )
    |> check_constraint(:event_type, name: :agent_memory_events_type_check)
    |> check_constraint(:role, name: :agent_memory_events_role_check)
    |> check_constraint(:privacy_class, name: :agent_memory_events_privacy_class_check)
    |> check_constraint(:source_start_sequence, name: :agent_memory_events_source_range_check)
  end
end
