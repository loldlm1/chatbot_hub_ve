defmodule AgenticAssistantPlatformVe.Chat.Session do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(active closed expired)
  @scope_types ~w(tenant organization)
  @public_id_prefix "chat_sess_"
  @public_id_bytes 18

  schema "chat_sessions" do
    field :public_id, :string
    field :scope_type, :string, default: "tenant"
    field :status, :string, default: "active"
    field :origin, :string
    field :anonymous_ref, :string
    field :metadata, :map, default: %{}
    field :last_seen_at, :utc_datetime
    field :expires_at, :utc_datetime

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    has_many :messages, Message, foreign_key: :chat_session_id

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def public_id_prefix, do: @public_id_prefix

  def create_changeset(session, attrs) do
    session
    |> cast(attrs, [
      :tenant_id,
      :scope_type,
      :organization_id,
      :assistant_id,
      :public_id,
      :status,
      :origin,
      :anonymous_ref,
      :metadata,
      :last_seen_at,
      :expires_at
    ])
    |> put_generated_public_id()
    |> validate_common()
  end

  def update_changeset(session, attrs) do
    session
    |> cast(attrs, [:status, :metadata, :last_seen_at, :expires_at])
    |> validate_common()
  end

  def touch_changeset(session, attrs) do
    session
    |> cast(attrs, [:last_seen_at, :expires_at, :status])
    |> validate_required([:last_seen_at, :expires_at, :status])
    |> validate_inclusion(:status, @statuses)
    |> check_constraint(:status, name: :chat_sessions_status_check)
  end

  def generate_public_id do
    random =
      @public_id_bytes
      |> :crypto.strong_rand_bytes()
      |> Base.url_encode64(padding: false)

    @public_id_prefix <> random
  end

  def active?(%__MODULE__{status: "active"} = session) do
    DateTime.compare(session.expires_at, DateTime.utc_now(:second)) == :gt
  end

  def active?(%__MODULE__{}), do: false

  defp put_generated_public_id(changeset) do
    case get_field(changeset, :public_id) do
      value when is_binary(value) and value != "" -> changeset
      _other -> put_change(changeset, :public_id, generate_public_id())
    end
  end

  defp validate_common(changeset) do
    changeset
    |> validate_required([:scope_type, :public_id, :status, :origin, :last_seen_at, :expires_at])
    |> validate_inclusion(:scope_type, @scope_types)
    |> validate_owner()
    |> validate_format(:public_id, ~r/^chat_sess_[A-Za-z0-9_-]+$/)
    |> validate_length(:origin, min: 8, max: 2_048)
    |> validate_length(:anonymous_ref, max: 160)
    |> validate_inclusion(:status, @statuses)
    |> validate_metadata_map()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> unique_constraint(:public_id)
    |> check_constraint(:status, name: :chat_sessions_status_check)
    |> check_constraint(:scope_type, name: :chat_sessions_scope_type_check)
    |> check_constraint(:scope_type, name: :chat_sessions_owner_check)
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
        add_error(changeset, :tenant_id, "is required for tenant sessions")

      {"tenant", _tenant_id, _organization_id, _assistant_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant sessions")

      {"organization", _tenant_id, nil, _assistant_id} ->
        add_error(changeset, :organization_id, "is required for organization sessions")

      {"organization", _tenant_id, _organization_id, nil} ->
        add_error(changeset, :assistant_id, "is required for organization sessions")

      {"organization", _tenant_id, _organization_id, _assistant_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization sessions")

      _other ->
        changeset
    end
  end

  defp validate_metadata_map(changeset) do
    validate_change(changeset, :metadata, fn :metadata, value ->
      if is_map(value), do: [], else: [metadata: "must be a map"]
    end)
  end
end
