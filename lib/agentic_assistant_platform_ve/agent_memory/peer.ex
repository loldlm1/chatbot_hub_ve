defmodule AgenticAssistantPlatformVe.AgentMemory.Peer do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgentMemory.ChangesetHelpers
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @peer_types ~w(shopper assistant operator store system)

  schema "agent_memory_peers" do
    field :peer_key, :string
    field :peer_type, :string
    field :display_label, :string
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def peer_types, do: @peer_types
  def assistant_key, do: "assistant:default"
  def shopper_key(session_key), do: "shopper:#{session_key}"
  def store_key, do: "store:default"
  def system_key, do: "system:default"

  def changeset(peer, attrs) do
    peer
    |> cast(attrs, [:tenant_id, :peer_key, :peer_type, :display_label, :metadata])
    |> validate_required([:tenant_id, :peer_key, :peer_type])
    |> validate_length(:peer_key, min: 1, max: 160)
    |> validate_length(:display_label, max: 160)
    |> validate_inclusion(:peer_type, @peer_types)
    |> ChangesetHelpers.validate_metadata_map([:metadata])
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint([:tenant_id, :peer_key],
      name: :agent_memory_peers_tenant_peer_key_index
    )
    |> check_constraint(:peer_type, name: :agent_memory_peers_peer_type_check)
  end
end
