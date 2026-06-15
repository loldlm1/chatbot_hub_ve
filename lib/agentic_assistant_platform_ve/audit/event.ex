defmodule AgenticAssistantPlatformVe.Audit.Event do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  schema "audit_events" do
    field :action, :string
    field :target_type, :string
    field :target_id, :string
    field :metadata, :map, default: %{}
    field :ip, :string
    field :user_agent, :string

    belongs_to :accounts_user, User
    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(event, attrs) do
    event
    |> cast(attrs, [
      :accounts_user_id,
      :tenant_id,
      :action,
      :target_type,
      :target_id,
      :metadata,
      :ip,
      :user_agent
    ])
    |> validate_required([:action, :metadata])
    |> validate_length(:action, min: 2, max: 120)
    |> validate_length(:target_type, max: 120)
    |> validate_length(:target_id, max: 120)
    |> validate_length(:ip, max: 80)
    |> validate_length(:user_agent, max: 500)
    |> validate_change(:metadata, fn :metadata, metadata ->
      if is_map(metadata), do: [], else: [metadata: "must be a map"]
    end)
    |> foreign_key_constraint(:accounts_user_id)
    |> foreign_key_constraint(:tenant_id)
  end
end
