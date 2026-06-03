defmodule ChatbotHubVe.AgentMemory.PeerCard do
  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.AgentMemory.ChangesetHelpers
  alias ChatbotHubVe.AgentMemory.Observation
  alias ChatbotHubVe.AgentMemory.Peer
  alias ChatbotHubVe.Chat.Session, as: ChatSession
  alias ChatbotHubVe.Tenants.Tenant

  @entry_types ~w(identity preference trait instruction)
  @statuses ~w(active superseded rejected)
  @privacy_classes ~w(redacted_message safe_metadata derived)
  @max_items_per_type 40

  schema "agent_memory_peer_cards" do
    field :entry_type, :string
    field :status, :string, default: "active"
    field :content, :string
    field :content_hash, :binary
    field :position, :integer, default: 1
    field :source_start_sequence, :integer
    field :source_end_sequence, :integer
    field :source_message_ids, {:array, :integer}, default: []
    field :source_observation_ids, {:array, :integer}, default: []
    field :privacy_class, :string, default: "derived"
    field :retention_policy, :string
    field :expires_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :observer_peer, Peer
    belongs_to :observed_peer, Peer
    belongs_to :chat_session, ChatSession
    belongs_to :source_observation, Observation

    timestamps(type: :utc_datetime)
  end

  def entry_types, do: @entry_types
  def statuses, do: @statuses
  def max_items_per_type, do: @max_items_per_type

  def changeset(peer_card, attrs) do
    peer_card
    |> cast(attrs, [
      :tenant_id,
      :observer_peer_id,
      :observed_peer_id,
      :chat_session_id,
      :source_observation_id,
      :entry_type,
      :status,
      :content,
      :content_hash,
      :position,
      :source_start_sequence,
      :source_end_sequence,
      :source_message_ids,
      :source_observation_ids,
      :privacy_class,
      :retention_policy,
      :expires_at,
      :metadata
    ])
    |> ChangesetHelpers.put_content_hash(:content)
    |> validate_required([
      :tenant_id,
      :observer_peer_id,
      :observed_peer_id,
      :entry_type,
      :status,
      :content,
      :content_hash,
      :position,
      :privacy_class
    ])
    |> ChangesetHelpers.validate_retention_policy()
    |> validate_length(:content, min: 1, max: 1_000)
    |> validate_inclusion(:entry_type, @entry_types)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:privacy_class, @privacy_classes)
    |> validate_number(:position, greater_than: 0, less_than_or_equal_to: @max_items_per_type)
    |> ChangesetHelpers.validate_binary_hash(:content_hash)
    |> ChangesetHelpers.validate_metadata_map([:metadata])
    |> ChangesetHelpers.validate_integer_list([:source_message_ids, :source_observation_ids])
    |> ChangesetHelpers.validate_source_range()
    |> ChangesetHelpers.validate_source_reference(observation_fields: [:source_observation_ids])
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:observer_peer_id)
    |> foreign_key_constraint(:observed_peer_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:source_observation_id)
    |> unique_constraint(
      [:tenant_id, :observer_peer_id, :observed_peer_id, :entry_type, :content_hash],
      name: :agent_memory_peer_cards_tenant_peer_entry_index
    )
    |> check_constraint(:entry_type, name: :agent_memory_peer_cards_entry_type_check)
    |> check_constraint(:status, name: :agent_memory_peer_cards_status_check)
    |> check_constraint(:position, name: :agent_memory_peer_cards_position_check)
    |> check_constraint(:privacy_class, name: :am_peer_cards_privacy_class_check)
    |> check_constraint(:source_start_sequence, name: :am_peer_cards_source_range_check)
  end
end
