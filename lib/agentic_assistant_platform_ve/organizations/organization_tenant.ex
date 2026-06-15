defmodule AgenticAssistantPlatformVe.Organizations.OrganizationTenant do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @relationship_types ~w(member franchise anchor managed)
  @statuses ~w(active disabled)

  schema "organization_tenants" do
    field :relationship_type, :string, default: "member"
    field :status, :string, default: "active"
    field :display_order, :integer, default: 0
    field :metadata, :map, default: %{}

    belongs_to :organization, Organization
    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def relationship_types, do: @relationship_types
  def statuses, do: @statuses

  def changeset(membership, attrs) do
    membership
    |> cast(attrs, [
      :organization_id,
      :tenant_id,
      :relationship_type,
      :status,
      :display_order,
      :metadata
    ])
    |> validate_common()
  end

  def update_changeset(membership, attrs) do
    membership
    |> cast(attrs, [:relationship_type, :status, :display_order, :metadata])
    |> validate_common()
  end

  defp validate_common(changeset) do
    changeset
    |> validate_required([
      :organization_id,
      :tenant_id,
      :relationship_type,
      :status,
      :display_order,
      :metadata
    ])
    |> validate_inclusion(:relationship_type, @relationship_types)
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:display_order, greater_than_or_equal_to: 0)
    |> validate_map(:metadata)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint([:organization_id, :tenant_id])
    |> check_constraint(:relationship_type,
      name: :organization_tenants_relationship_type_check
    )
    |> check_constraint(:status, name: :organization_tenants_status_check)
    |> check_constraint(:display_order, name: :organization_tenants_display_order_check)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
