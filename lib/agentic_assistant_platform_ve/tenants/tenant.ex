defmodule AgenticAssistantPlatformVe.Tenants.Tenant do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin

  @statuses ~w(active disabled suspended)
  @tiers ~w(starter growth enterprise)
  @public_id_prefix "ten_"
  @public_id_bytes 12

  schema "tenants" do
    field :name, :string
    field :public_id, :string
    field :status, :string, default: "active"
    field :tier, :string, default: "starter"
    field :settings, :map, default: %{}

    has_many :origins, TenantOrigin
    belongs_to :organization, AgenticAssistantPlatformVe.Organizations.Organization

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def tiers, do: @tiers

  def create_changeset(tenant, attrs) do
    tenant
    |> cast(attrs, [:name, :status, :tier, :settings])
    |> put_generated_public_id()
    |> validate_common()
  end

  def update_changeset(tenant, attrs) do
    tenant
    |> cast(attrs, [:name, :status, :tier, :settings])
    |> validate_common()
  end

  def system_changeset(tenant, attrs) do
    tenant
    |> cast(attrs, [:name, :public_id, :status, :tier, :settings])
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
      _ -> put_change(changeset, :public_id, generate_public_id())
    end
  end

  defp validate_common(changeset) do
    changeset
    |> validate_required([:name, :public_id, :status, :tier])
    |> validate_length(:name, min: 2, max: 160)
    |> validate_format(:public_id, ~r/^ten_[A-Za-z0-9_-]+$/)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:tier, @tiers)
    |> unique_constraint(:public_id)
    |> check_constraint(:status, name: :tenants_status_check)
    |> check_constraint(:tier, name: :tenants_tier_check)
  end
end
