defmodule AgenticAssistantPlatformVe.Organizations do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Organizations.Organization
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

  def list_tenants(%Organization{} = organization, opts \\ []) do
    status = Keyword.get(opts, :status, "active")

    from(t in Tenant,
      where: t.organization_id == ^organization.id and t.status == ^status,
      order_by: [asc: t.name, asc: t.id]
    )
    |> Repo.all()
  end

  @doc "Assigns administrative grouping once; it grants no retrieval or provider authority."
  def assign_tenant(
        %Organization{} = organization,
        %AgenticAssistantPlatformVe.Tenants.Scope{} = scope
      ) do
    with {:ok, _} <- AgenticAssistantPlatformVe.Tenants.ensure_active_scope(scope) do
      Repo.transaction(fn ->
        organization =
          Repo.one(
            from(o in Organization,
              where:
                o.id == ^organization.id and o.public_id == ^organization.public_id and
                  o.status == "active",
              lock: "FOR SHARE"
            )
          )

        if is_nil(organization), do: Repo.rollback(:forbidden)

        query =
          from(t in Tenant,
            where:
              t.id == ^scope.tenant_id and t.public_id == ^scope.tenant_public_id and
                t.status == "active" and is_nil(t.organization_id),
            select: t
          )

        case Repo.update_all(query,
               set: [organization_id: organization.id, updated_at: DateTime.utc_now(:second)]
             ) do
          {1, [tenant]} ->
            tenant

          {0, []} ->
            case Repo.get_by(Tenant, id: scope.tenant_id, public_id: scope.tenant_public_id) do
              nil -> Repo.rollback(:not_found)
              %Tenant{status: status} when status != "active" -> Repo.rollback(:tenant_inactive)
              %Tenant{organization_id: id} = tenant when id == organization.id -> tenant
              _ -> Repo.rollback(:already_assigned)
            end
        end
      end)
    end
  end

  def assign_tenant(_, _), do: {:error, :invalid_scope}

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

  defp public_id_collision?(changeset), do: Keyword.has_key?(changeset.errors, :public_id)

  defp filter_organizations(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query -> where(query, [organization], organization.status == ^status)
      {:kind, kind}, query -> where(query, [organization], organization.kind == ^kind)
      {_key, _value}, query -> query
    end)
  end
end
