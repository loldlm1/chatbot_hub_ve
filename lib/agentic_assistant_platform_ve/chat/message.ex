defmodule AgenticAssistantPlatformVe.Chat.Message do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @roles ~w(user assistant system)

  schema "chat_messages" do
    field :role, :string
    field :sequence, :integer
    field :content_redacted, :string
    field :content_hash, :binary
    field :redaction_metadata, :map, default: %{}
    field :metadata, :map, default: %{}
    field :retention_until, :utc_datetime

    belongs_to :tenant, Tenant
    belongs_to :session, Session, foreign_key: :chat_session_id

    timestamps(type: :utc_datetime)
  end

  def roles, do: @roles

  def create_changeset(message, attrs) do
    message
    |> cast(attrs, [
      :tenant_id,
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
      :chat_session_id,
      :role,
      :sequence,
      :content_redacted,
      :content_hash,
      :retention_until
    ])
    |> validate_required([:tenant_id])
    |> validate_inclusion(:role, @roles)
    |> validate_number(:sequence, greater_than: 0)
    |> validate_length(:content_redacted, min: 1, max: 8_000)
    |> validate_metadata_map(:redaction_metadata)
    |> validate_metadata_map(:metadata)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> unique_constraint([:chat_session_id, :sequence])
    |> check_constraint(:role, name: :chat_messages_role_check)
    |> check_constraint(:sequence, name: :chat_messages_sequence_positive_check)
  end

  defp validate_metadata_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
