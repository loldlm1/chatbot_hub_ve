defmodule AgenticAssistantPlatformVe.Chat.Session do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(active closed expired)
  @public_id_prefix "chat_sess_"
  @public_id_bytes 18

  schema "chat_sessions" do
    field :public_id, :string
    field :status, :string, default: "active"
    field :origin, :string
    field :capability_digest, :binary, redact: true
    field :anonymous_ref, :string
    field :metadata, :map, default: %{}
    field :last_seen_at, :utc_datetime
    field :expires_at, :utc_datetime
    field :conversation_version, :integer, default: 1
    field :next_turn_sequence, :integer, default: 1
    field :summary_redacted, :string
    field :summary_covered_sequence, :integer
    field :summary_version, :integer
    field :summary_expires_at, :utc_datetime

    belongs_to :tenant, Tenant
    has_many :messages, Message, foreign_key: :chat_session_id

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def public_id_prefix, do: @public_id_prefix

  def create_changeset(session, attrs) do
    session
    |> cast(attrs, [
      :tenant_id,
      :public_id,
      :status,
      :origin,
      :capability_digest,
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
    |> validate_required([:tenant_id])
    |> validate_format(:public_id, ~r/^chat_sess_[A-Za-z0-9_-]+$/)
    |> validate_length(:origin, min: 8, max: 2_048)
    |> validate_length(:anonymous_ref, max: 160)
    |> validate_inclusion(:status, @statuses)
    |> validate_metadata_map()
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint(:public_id)
    |> check_constraint(:status, name: :chat_sessions_status_check)
  end

  defp validate_metadata_map(changeset) do
    validate_change(changeset, :metadata, fn :metadata, value ->
      if is_map(value), do: [], else: [metadata: "must be a map"]
    end)
  end
end
