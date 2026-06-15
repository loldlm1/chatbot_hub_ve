defmodule AgenticAssistantPlatformVe.AgentMemory.Session do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgentMemory.ChangesetHelpers
  alias AgenticAssistantPlatformVe.Chat.Session, as: ChatSession
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(active closed expired)

  schema "agent_memory_sessions" do
    field :session_key, :string
    field :status, :string, default: "active"
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :chat_session, ChatSession

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(session, attrs) do
    session
    |> cast(attrs, [:tenant_id, :chat_session_id, :session_key, :status, :metadata])
    |> validate_required([:tenant_id, :chat_session_id, :session_key, :status])
    |> validate_length(:session_key, min: 1, max: 160)
    |> validate_inclusion(:status, @statuses)
    |> ChangesetHelpers.validate_metadata_map([:metadata])
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> unique_constraint([:tenant_id, :chat_session_id],
      name: :agent_memory_sessions_tenant_chat_session_index
    )
    |> unique_constraint([:tenant_id, :session_key],
      name: :agent_memory_sessions_tenant_session_key_index
    )
    |> check_constraint(:status, name: :agent_memory_sessions_status_check)
  end
end
