defmodule AgenticAssistantPlatformVe.Organizations.Organization do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Organizations.OrganizationOrigin
  alias AgenticAssistantPlatformVe.Organizations.OrganizationTenant

  @statuses ~w(active disabled suspended)
  @kinds ~w(mall franchise network other)
  @public_id_prefix "org_"
  @public_id_bytes 12

  schema "organizations" do
    field :name, :string
    field :public_id, :string
    field :status, :string, default: "active"
    field :kind, :string, default: "other"
    field :settings, :map, default: %{}
    field :metadata, :map, default: %{}

    has_many :memberships, OrganizationTenant
    has_many :origins, OrganizationOrigin

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}

  def statuses, do: @statuses
  def kinds, do: @kinds

  def create_changeset(organization, attrs) do
    organization
    |> cast(attrs, [:name, :status, :kind, :settings, :metadata])
    |> put_generated_public_id()
    |> validate_common()
  end

  def update_changeset(organization, attrs) do
    organization
    |> cast(attrs, [:name, :status, :kind, :settings, :metadata])
    |> validate_common()
  end

  def system_changeset(organization, attrs) do
    organization
    |> cast(attrs, [:name, :public_id, :status, :kind, :settings, :metadata])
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
    |> validate_required([:name, :public_id, :status, :kind, :settings, :metadata])
    |> validate_length(:name, min: 2, max: 160)
    |> validate_format(:public_id, ~r/^org_[A-Za-z0-9_-]+$/)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:kind, @kinds)
    |> validate_map(:settings)
    |> validate_map(:metadata)
    |> unique_constraint(:public_id)
    |> check_constraint(:status, name: :organizations_status_check)
    |> check_constraint(:kind, name: :organizations_kind_check)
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
