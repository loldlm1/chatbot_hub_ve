defmodule AgenticAssistantPlatformVe.Organizations.OrganizationOrigin do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin

  @statuses ~w(active disabled)
  @origin_error "must be a valid http or https origin without a path"

  schema "organization_origins" do
    field :origin, :string
    field :status, :string, default: "active"

    belongs_to :organization, Organization

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(origin, attrs) do
    origin
    |> cast(attrs, [:origin, :status])
    |> update_change(:origin, &normalize_origin!/1)
    |> validate_required([:organization_id, :origin, :status])
    |> validate_origin()
    |> validate_inclusion(:status, @statuses)
    |> unique_constraint(:origin, name: :organization_origins_organization_id_origin_index)
    |> foreign_key_constraint(:organization_id)
    |> check_constraint(:status, name: :organization_origins_status_check)
  end

  def normalize_origin(origin), do: TenantOrigin.normalize_origin(origin)

  defp normalize_origin!(origin) do
    case normalize_origin(origin) do
      {:ok, normalized} -> normalized
      :error -> origin
    end
  end

  defp validate_origin(changeset) do
    validate_change(changeset, :origin, fn :origin, origin ->
      case normalize_origin(origin) do
        {:ok, _origin} -> []
        :error -> [origin: @origin_error]
      end
    end)
  end
end
