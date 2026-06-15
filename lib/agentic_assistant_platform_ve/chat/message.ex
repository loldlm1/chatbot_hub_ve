defmodule AgenticAssistantPlatformVe.Chat.Message do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @roles ~w(user assistant system)
  @scope_types ~w(tenant organization)

  schema "chat_messages" do
    field :scope_type, :string, default: "tenant"
    field :role, :string
    field :sequence, :integer
    field :content_redacted, :string
    field :content_hash, :binary
    field :redaction_metadata, :map, default: %{}
    field :metadata, :map, default: %{}
    field :retention_until, :utc_datetime

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :session, Session, foreign_key: :chat_session_id

    timestamps(type: :utc_datetime)
  end

  def roles, do: @roles

  def create_changeset(message, attrs) do
    message
    |> cast(attrs, [
      :tenant_id,
      :scope_type,
      :organization_id,
      :assistant_id,
      :chat_session_id,
      :role,
      :sequence,
      :content_redacted,
      :content_hash,
      :redaction_metadata,
      :metadata,
      :retention_until
    ])
    |> validate_required([
      :scope_type,
      :chat_session_id,
      :role,
      :sequence,
      :content_redacted,
      :content_hash,
      :retention_until
    ])
    |> validate_inclusion(:scope_type, @scope_types)
    |> validate_owner()
    |> validate_inclusion(:role, @roles)
    |> validate_number(:sequence, greater_than: 0)
    |> validate_length(:content_redacted, min: 1, max: 1_500)
    |> validate_metadata_map(:redaction_metadata)
    |> validate_metadata_map(:metadata)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> unique_constraint([:chat_session_id, :sequence])
    |> check_constraint(:scope_type, name: :chat_messages_scope_type_check)
    |> check_constraint(:scope_type, name: :chat_messages_owner_check)
    |> check_constraint(:role, name: :chat_messages_role_check)
    |> check_constraint(:sequence, name: :chat_messages_sequence_positive_check)
  end

  defp validate_owner(changeset) do
    case {get_field(changeset, :scope_type), get_field(changeset, :tenant_id),
          get_field(changeset, :organization_id), get_field(changeset, :assistant_id)} do
      {"tenant", tenant_id, nil, _assistant_id} when is_integer(tenant_id) ->
        changeset

      {"organization", nil, organization_id, assistant_id}
      when is_integer(organization_id) and is_integer(assistant_id) ->
        changeset

      {"tenant", nil, _organization_id, _assistant_id} ->
        add_error(changeset, :tenant_id, "is required for tenant messages")

      {"tenant", _tenant_id, _organization_id, _assistant_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant messages")

      {"organization", _tenant_id, nil, _assistant_id} ->
        add_error(changeset, :organization_id, "is required for organization messages")

      {"organization", _tenant_id, _organization_id, nil} ->
        add_error(changeset, :assistant_id, "is required for organization messages")

      {"organization", _tenant_id, _organization_id, _assistant_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization messages")

      _other ->
        changeset
    end
  end

  defp validate_metadata_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
