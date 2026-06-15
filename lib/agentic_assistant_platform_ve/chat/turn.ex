defmodule AgenticAssistantPlatformVe.Chat.Turn do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(queued running completed failed cancelled)
  @public_statuses ~w(searching thinking tool_running completed failed cancelled)
  @scope_types ~w(tenant organization)
  @public_id_prefix "chat_turn_"
  @public_id_bytes 18

  schema "chat_turns" do
    field :public_id, :string
    field :scope_type, :string, default: "tenant"
    field :client_turn_id, :string
    field :status, :string, default: "queued"
    field :public_status, :string, default: "searching"
    field :retry_count, :integer, default: 0
    field :error_type, :string
    field :error_message, :string
    field :started_at, :utc_datetime
    field :deadline_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :session, Session, foreign_key: :chat_session_id
    belongs_to :user_message, Message
    belongs_to :assistant_message, Message

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def public_statuses, do: @public_statuses
  def public_id_prefix, do: @public_id_prefix

  def create_changeset(turn, attrs) do
    turn
    |> cast(attrs, [
      :tenant_id,
      :scope_type,
      :organization_id,
      :assistant_id,
      :chat_session_id,
      :user_message_id,
      :assistant_message_id,
      :public_id,
      :client_turn_id,
      :status,
      :public_status,
      :retry_count,
      :error_type,
      :error_message,
      :started_at,
      :deadline_at,
      :completed_at,
      :metadata
    ])
    |> put_generated_public_id()
    |> validate_common()
  end

  def update_changeset(turn, attrs) do
    turn
    |> cast(attrs, [
      :assistant_message_id,
      :status,
      :public_status,
      :retry_count,
      :error_type,
      :error_message,
      :started_at,
      :deadline_at,
      :completed_at,
      :metadata
    ])
    |> validate_common()
  end

  def generate_public_id do
    random =
      @public_id_bytes
      |> :crypto.strong_rand_bytes()
      |> Base.url_encode64(padding: false)

    @public_id_prefix <> random
  end

  defp put_generated_public_id(changeset) do
    case get_field(changeset, :public_id) do
      value when is_binary(value) and value != "" -> changeset
      _other -> put_change(changeset, :public_id, generate_public_id())
    end
  end

  defp validate_common(changeset) do
    changeset
    |> validate_required([
      :scope_type,
      :chat_session_id,
      :user_message_id,
      :public_id,
      :client_turn_id,
      :status,
      :public_status,
      :retry_count
    ])
    |> validate_inclusion(:scope_type, @scope_types)
    |> validate_owner()
    |> validate_format(:public_id, ~r/^chat_turn_[A-Za-z0-9_-]+$/)
    |> validate_length(:client_turn_id, min: 8, max: 160)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:public_status, @public_statuses)
    |> validate_number(:retry_count, greater_than_or_equal_to: 0)
    |> validate_length(:error_type, max: 80)
    |> validate_length(:error_message, max: 500)
    |> validate_metadata_map()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:user_message_id)
    |> foreign_key_constraint(:assistant_message_id)
    |> unique_constraint(:public_id)
    |> unique_constraint([:tenant_id, :chat_session_id, :client_turn_id],
      name: :chat_turns_tenant_session_client_turn_index
    )
    |> unique_constraint([:scope_type, :chat_session_id, :client_turn_id],
      name: :chat_turns_scope_session_client_turn_index
    )
    |> check_constraint(:status, name: :chat_turns_status_check)
    |> check_constraint(:public_status, name: :chat_turns_public_status_check)
    |> check_constraint(:scope_type, name: :chat_turns_scope_type_check)
    |> check_constraint(:scope_type, name: :chat_turns_owner_check)
    |> check_constraint(:retry_count, name: :chat_turns_retry_count_nonnegative_check)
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
        add_error(changeset, :tenant_id, "is required for tenant turns")

      {"tenant", _tenant_id, _organization_id, _assistant_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant turns")

      {"organization", _tenant_id, nil, _assistant_id} ->
        add_error(changeset, :organization_id, "is required for organization turns")

      {"organization", _tenant_id, _organization_id, nil} ->
        add_error(changeset, :assistant_id, "is required for organization turns")

      {"organization", _tenant_id, _organization_id, _assistant_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization turns")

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
