defmodule AgenticAssistantPlatformVe.Assistants.KnowledgeScope do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScopeTenant
  alias AgenticAssistantPlatformVe.Organizations.Organization

  @statuses ~w(active disabled)
  @visibilities ~w(private)
  @public_id_prefix "ks_"
  @public_id_bytes 12

  schema "knowledge_scopes" do
    field :public_id, :string
    field :name, :string
    field :status, :string, default: "active"
    field :visibility, :string, default: "private"
    field :settings, :map, default: %{}
    field :metadata, :map, default: %{}

    belongs_to :assistant, Assistant
    belongs_to :organization, Organization

    has_many :scope_tenants, KnowledgeScopeTenant

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def visibilities, do: @visibilities

  def create_changeset(scope, attrs) do
    scope
    |> cast(attrs, [
      :assistant_id,
      :organization_id,
      :name,
      :status,
      :visibility,
      :settings,
      :metadata
    ])
    |> put_generated_public_id()
    |> validate_common()
  end

  def update_changeset(scope, attrs) do
    scope
    |> cast(attrs, [:name, :status, :settings, :metadata])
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
    |> normalize_text(:name)
    |> validate_required([
      :public_id,
      :assistant_id,
      :name,
      :status,
      :visibility,
      :settings,
      :metadata
    ])
    |> validate_length(:name, min: 2, max: 160)
    |> validate_format(:public_id, ~r/^ks_[A-Za-z0-9_-]+$/)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:visibility, @visibilities)
    |> validate_map(:settings)
    |> validate_map(:metadata)
    |> unique_constraint(:public_id)
    |> unique_constraint([:assistant_id, :name])
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:organization_id)
    |> check_constraint(:status, name: :knowledge_scopes_status_check)
    |> check_constraint(:visibility, name: :knowledge_scopes_visibility_check)
  end

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
