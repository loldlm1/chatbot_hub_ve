defmodule AgenticAssistantPlatformVe.Organizations do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Organizations.OrganizationOrigin
  alias AgenticAssistantPlatformVe.Organizations.OrganizationTenant
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @public_id_collision_attempts 3

  def list_organizations(opts \\ []) do
    Organization
    |> filter_organizations(opts)
    |> order_by([organization], asc: organization.name)
    |> Repo.all()
  end

  def get_organization!(id), do: Repo.get!(Organization, id)
  def get_organization(id), do: Repo.get(Organization, id)

  def get_organization_by_public_id(public_id) when is_binary(public_id) do
    Repo.get_by(Organization, public_id: public_id)
  end

  def get_organization_by_public_id(_public_id), do: nil

  def ensure_default_assistant(%Organization{} = organization) do
    Assistants.ensure_default_organization_assistant(organization)
  end

  def create_organization(attrs \\ %{}) do
    do_create_organization(attrs, @public_id_collision_attempts)
  end

  def change_new_organization(attrs \\ %{}) do
    Organization.create_changeset(%Organization{}, attrs)
  end

  def change_organization(%Organization{} = organization, attrs \\ %{}) do
    Organization.update_changeset(organization, attrs)
  end

  def update_organization(%Organization{} = organization, attrs) do
    organization
    |> Organization.update_changeset(attrs)
    |> Repo.update()
  end

  def disable_organization(%Organization{} = organization) do
    update_organization(organization, %{status: "disabled"})
  end

  def list_memberships(%Organization{} = organization, opts \\ []) do
    OrganizationTenant
    |> where([membership], membership.organization_id == ^organization.id)
    |> filter_memberships(opts)
    |> order_by([membership], asc: membership.display_order, asc: membership.id)
    |> preload(:tenant)
    |> Repo.all()
  end

  def list_tenants(%Organization{} = organization, opts \\ []) do
    organization
    |> list_memberships(Keyword.put_new(opts, :status, "active"))
    |> Enum.map(& &1.tenant)
  end

  def get_membership(%Organization{} = organization, tenant_id) do
    Repo.get_by(OrganizationTenant, organization_id: organization.id, tenant_id: tenant_id)
  end

  def add_tenant(organization, tenant_or_id, attrs \\ %{})

  def add_tenant(%Organization{} = organization, %Tenant{} = tenant, attrs) do
    add_tenant(organization, tenant.id, attrs)
  end

  def add_tenant(%Organization{} = organization, tenant_id, attrs)
      when is_integer(tenant_id) do
    attrs =
      attrs
      |> membership_attrs()
      |> Map.put(:organization_id, organization.id)
      |> Map.put(:tenant_id, tenant_id)
      |> Map.put(:status, "active")

    case get_membership(organization, tenant_id) do
      %OrganizationTenant{} = membership ->
        membership
        |> OrganizationTenant.update_changeset(attrs)
        |> Repo.update()

      nil ->
        %OrganizationTenant{}
        |> OrganizationTenant.changeset(attrs)
        |> Repo.insert()
    end
  end

  def add_tenant(%Organization{}, _tenant_id, _attrs), do: {:error, :invalid_tenant}

  def remove_tenant(%Organization{} = organization, tenant_id) when is_integer(tenant_id) do
    case get_membership(organization, tenant_id) do
      %OrganizationTenant{} = membership ->
        membership
        |> OrganizationTenant.update_changeset(%{status: "disabled"})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def remove_tenant(%Organization{}, _tenant_id), do: {:error, :not_found}

  def list_origins(%Organization{} = organization) do
    OrganizationOrigin
    |> where([origin], origin.organization_id == ^organization.id)
    |> order_by([origin], asc: origin.origin)
    |> Repo.all()
  end

  def add_origin(%Organization{} = organization, attrs) do
    %OrganizationOrigin{organization_id: organization.id}
    |> OrganizationOrigin.changeset(attrs)
    |> Repo.insert()
  end

  def disable_origin(%Organization{} = organization, origin_id) do
    case get_origin(organization, origin_id) do
      %OrganizationOrigin{} = origin ->
        origin
        |> OrganizationOrigin.changeset(%{status: "disabled"})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def origin_allowed?(%Organization{} = organization, origin) do
    case OrganizationOrigin.normalize_origin(origin) do
      {:ok, normalized_origin} ->
        Repo.exists?(
          from organization_origin in OrganizationOrigin,
            where:
              organization_origin.organization_id == ^organization.id and
                organization_origin.origin == ^normalized_origin and
                organization_origin.status == "active"
        )

      :error ->
        false
    end
  end

  defp do_create_organization(_attrs, 0), do: {:error, :public_id_collision}

  defp do_create_organization(attrs, attempts) do
    %Organization{}
    |> Organization.create_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, organization} ->
        {:ok, organization}

      {:error, changeset} = error ->
        if public_id_collision?(changeset) and attempts > 1 do
          do_create_organization(attrs, attempts - 1)
        else
          error
        end
    end
  end

  defp get_origin(%Organization{} = organization, origin_id) do
    Repo.get_by(OrganizationOrigin, id: origin_id, organization_id: organization.id)
  end

  defp public_id_collision?(changeset), do: Keyword.has_key?(changeset.errors, :public_id)

  defp filter_organizations(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query -> where(query, [organization], organization.status == ^status)
      {:kind, kind}, query -> where(query, [organization], organization.kind == ^kind)
      {_key, _value}, query -> query
    end)
  end

  defp filter_memberships(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query ->
        where(query, [membership], membership.status == ^status)

      {:relationship_type, relationship_type}, query ->
        where(query, [membership], membership.relationship_type == ^relationship_type)

      {_key, _value}, query ->
        query
    end)
  end

  defp membership_attrs(attrs) do
    attrs = Map.new(attrs || %{})

    %{}
    |> maybe_put(:relationship_type, attrs[:relationship_type] || attrs["relationship_type"])
    |> maybe_put(:display_order, attrs[:display_order] || attrs["display_order"])
    |> maybe_put(:metadata, attrs[:metadata] || attrs["metadata"])
  end

  defp maybe_put(attrs, _key, nil), do: attrs
  defp maybe_put(attrs, _key, ""), do: attrs
  defp maybe_put(attrs, key, value), do: Map.put(attrs, key, value)
end
