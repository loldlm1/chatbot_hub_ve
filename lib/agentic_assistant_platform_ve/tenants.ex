defmodule AgenticAssistantPlatformVe.Tenants do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.AssistantProfile
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin

  @public_id_collision_attempts 3

  def list_tenants(opts \\ []) do
    Tenant
    |> filter_tenants(opts)
    |> order_by([tenant], asc: tenant.name)
    |> Repo.all()
  end

  def get_tenant!(id), do: Repo.get!(Tenant, id)

  def get_tenant_by_public_id(public_id) when is_binary(public_id) do
    Repo.get_by(Tenant, public_id: public_id)
  end

  def get_tenant_by_public_id(_public_id), do: nil

  def create_tenant(attrs \\ %{}) do
    do_create_tenant(attrs, @public_id_collision_attempts)
  end

  def change_new_tenant(attrs \\ %{}) do
    Tenant.create_changeset(%Tenant{}, attrs)
  end

  def update_tenant(%Tenant{} = tenant, attrs) do
    tenant
    |> Tenant.update_changeset(attrs)
    |> Repo.update()
  end

  def disable_tenant(%Tenant{} = tenant) do
    update_tenant(tenant, %{status: "disabled"})
  end

  def change_tenant(%Tenant{} = tenant, attrs \\ %{}) do
    Tenant.update_changeset(tenant, attrs)
  end

  def scope_for_tenant(%Tenant{} = tenant), do: Scope.from_tenant(tenant)

  def ensure_default_assistant(%Scope{} = scope) do
    Assistants.ensure_default_tenant_assistant(scope)
  end

  def ensure_default_assistant(%Tenant{} = tenant) do
    Assistants.ensure_default_tenant_assistant(tenant)
  end

  def fetch_scope_by_public_id(public_id) do
    case get_tenant_by_public_id(public_id) do
      %Tenant{} = tenant -> {:ok, scope_for_tenant(tenant)}
      nil -> {:error, :not_found}
    end
  end

  def ensure_active_scope(%Scope{} = scope) do
    if Scope.active?(scope) do
      {:ok, scope}
    else
      {:error, :tenant_inactive}
    end
  end

  def list_origins(%Scope{} = scope) do
    TenantOrigin
    |> where([origin], origin.tenant_id == ^scope.tenant_id)
    |> order_by([origin], asc: origin.origin)
    |> Repo.all()
  end

  def add_origin(%Scope{} = scope, attrs) do
    %TenantOrigin{tenant_id: scope.tenant_id}
    |> TenantOrigin.changeset(attrs)
    |> Repo.insert()
  end

  def disable_origin(%Scope{} = scope, origin_id) do
    case get_origin(scope, origin_id) do
      %TenantOrigin{} = origin ->
        origin
        |> TenantOrigin.changeset(%{status: "disabled"})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def origin_allowed?(%Scope{} = scope, origin) do
    case TenantOrigin.normalize_origin(origin) do
      {:ok, normalized_origin} ->
        Repo.exists?(
          from tenant_origin in TenantOrigin,
            where:
              tenant_origin.tenant_id == ^scope.tenant_id and
                tenant_origin.origin == ^normalized_origin and
                tenant_origin.status == "active"
        )

      :error ->
        false
    end
  end

  def get_assistant_profile(%Scope{} = scope) do
    Repo.get_by(AssistantProfile, tenant_id: scope.tenant_id)
  end

  def get_or_create_assistant_profile(%Scope{} = scope) do
    case get_assistant_profile(scope) do
      %AssistantProfile{} = profile ->
        {:ok, profile}

      nil ->
        %AssistantProfile{tenant_id: scope.tenant_id}
        |> AssistantProfile.changeset(%{})
        |> Repo.insert()
        |> case do
          {:ok, profile} ->
            {:ok, profile}

          {:error, changeset} = error ->
            if Keyword.has_key?(changeset.errors, :tenant_id) do
              case get_assistant_profile(scope) do
                %AssistantProfile{} = profile -> {:ok, profile}
                nil -> error
              end
            else
              error
            end
        end
    end
  end

  def change_assistant_profile(%AssistantProfile{} = profile, attrs \\ %{}) do
    AssistantProfile.changeset(profile, attrs)
  end

  def update_assistant_profile(%Scope{} = scope, %AssistantProfile{} = profile, attrs) do
    with :ok <- ensure_assistant_profile_tenant(scope, profile) do
      profile
      |> AssistantProfile.changeset(attrs)
      |> Repo.update()
    end
  end

  defp do_create_tenant(_attrs, 0), do: {:error, :public_id_collision}

  defp do_create_tenant(attrs, attempts) do
    %Tenant{}
    |> Tenant.create_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, tenant} ->
        {:ok, tenant}

      {:error, changeset} = error ->
        if public_id_collision?(changeset) and attempts > 1 do
          do_create_tenant(attrs, attempts - 1)
        else
          error
        end
    end
  end

  defp public_id_collision?(changeset), do: Keyword.has_key?(changeset.errors, :public_id)

  defp filter_tenants(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query -> where(query, [tenant], tenant.status == ^status)
      {:tier, tier}, query -> where(query, [tenant], tenant.tier == ^tier)
      {_key, _value}, query -> query
    end)
  end

  defp get_origin(%Scope{} = scope, origin_id) do
    Repo.get_by(TenantOrigin, id: origin_id, tenant_id: scope.tenant_id)
  end

  defp ensure_assistant_profile_tenant(%Scope{} = scope, %AssistantProfile{} = profile) do
    if profile.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end
end
