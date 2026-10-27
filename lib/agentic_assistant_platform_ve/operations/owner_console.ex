defmodule AgenticAssistantPlatformVe.Operations.OwnerConsole do
  @moduledoc "Fresh owner authorization and bounded, closed console projections."
  import Ecto.Query

  alias AgenticAssistantPlatformVe.{
    Accounts,
    ApiKeys,
    Audit,
    Ecommerce,
    Organizations,
    Providers,
    Repo,
    Tenants
  }

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Catalog.{ProductDocument, SyncRun}
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.{AssistantProfile, Tenant, TenantOrigin}

  @profile_fields ~w(enabled store_domain customer_segments jobs_to_be_done language_guidance selection_dimensions disambiguation_policy niche_boundaries operator_notes)
  @purposes %{
    "widget_chat" => {"widget", ["widget:chat"]},
    "catalog_read" => {"integration", ["integration:catalog:read"]},
    "catalog_events" => {"integration", ["integration:catalog:events"]}
  }

  def authorize_owner(id) when is_integer(id) do
    case Accounts.get_user(id) do
      %{role: "owner", status: "active"} = owner -> {:ok, owner}
      _ -> {:error, :forbidden}
    end
  end

  def authorize_owner(_), do: {:error, :forbidden}

  def list_stores(owner_id, params \\ %{}) do
    with {:ok, _} <- authorize_owner(owner_id),
         true <- Map.keys(params) -- ["q", "cursor"] == [],
         q when is_binary(q) and byte_size(q) <= 160 <- Map.get(params, "q", ""),
         {:ok, cursor} <- cursor(Map.get(params, "cursor")) do
      rows =
        Repo.all(
          from t in Tenant,
            where: t.id > ^cursor and ilike(t.name, ^("%" <> q <> "%")),
            order_by: [asc: t.id],
            limit: 51,
            select: %{id: t.id, public_id: t.public_id, name: t.name, status: t.status}
        )

      page = Enum.take(rows, 50)

      next =
        if length(rows) > 50, do: page |> List.last() |> Map.fetch!(:id) |> Integer.to_string()

      {:ok, %{stores: Enum.map(page, &Map.delete(&1, :id)), q: q, next_cursor: next}}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid_request}
    end
  end

  def fetch_store(owner_id, public_id) do
    with {:ok, _owner, tenant} <- authority(owner_id, public_id), do: {:ok, store_dto(tenant)}
  end

  @doc "Internal preview authority; never serialize its owner or scope."
  def preview_scope(owner_id, public_id) do
    with {:ok, owner, tenant} <- authority(owner_id, public_id),
         {:ok, scope} <- Tenants.ensure_active_scope(Tenants.scope_for_tenant(tenant)),
         do: {:ok, owner, scope}
  end

  def setup(owner_id, public_id, params \\ %{}) do
    with {:ok, _owner, tenant} <- authority(owner_id, public_id),
         :ok <- fields(params, ~w(keys_cursor origins_cursor)),
         {:ok, key_cursor} <- cursor(params["keys_cursor"]),
         {:ok, origin_cursor} <- cursor(params["origins_cursor"]) do
      scope = Tenants.scope_for_tenant(tenant)
      profile = Tenants.get_assistant_profile(scope) || %AssistantProfile{}

      {origins, next_origin} =
        from(o in TenantOrigin,
          where: o.tenant_id == ^tenant.id,
          select: map(o, [:id, :origin, :status])
        )
        |> descending_page(origin_cursor)

      {keys, next_key} =
        from(k in ApiKey,
          where: k.tenant_id == ^tenant.id,
          where:
            (k.token_type == "widget" and k.scopes == ^["widget:chat"]) or
              (k.token_type == "integration" and
                 (k.scopes == ^["integration:catalog:read"] or
                    k.scopes == ^["integration:catalog:events"]))
        )
        |> descending_page(key_cursor)

      {:ok,
       %{
         store: store_dto(tenant),
         profile: Map.take(profile, Enum.map(@profile_fields, &String.to_existing_atom/1)),
         origins: origins,
         keys: Enum.map(keys, &key_dto/1),
         next_origin_cursor: next_origin,
         next_key_cursor: next_key,
         origins_cursor: params["origins_cursor"],
         keys_cursor: params["keys_cursor"],
         organizations:
           Repo.all(
             from(o in Organization,
               where: o.status == "active",
               order_by: [asc: o.name, asc: o.id],
               limit: 100,
               select: map(o, [:public_id, :name, :status, :kind])
             )
           ),
         providers: provider_status(scope, tenant.status),
         connections: connection_status(scope),
         catalog: %{
           active_products:
             Repo.aggregate(
               from(p in ProductDocument,
                 where: p.tenant_id == ^tenant.id and p.catalog_status == "active"
               ),
               :count
             ),
           last_sync:
             Repo.one(
               from(s in SyncRun,
                 where: s.tenant_id == ^tenant.id,
                 order_by: [desc: s.id],
                 limit: 1,
                 select: map(s, [:status, :finished_at])
               )
             )
         }
       }}
    end
  end

  def activity(owner_id, public_id, params \\ %{}) do
    with {:ok, _owner, tenant} <- authority(owner_id, public_id) do
      AgenticAssistantPlatformVe.Operations.OwnerActivity.read(tenant, store_dto(tenant), params)
    end
  end

  def create_store(owner_id, attrs) do
    with :ok <- fields(attrs, ["name"]) do
      Repo.transaction(fn ->
        owner = locked_owner!(owner_id)
        tenant = result!(Tenants.create_tenant(attrs))
        audit!(owner, tenant, "owner.store.created")
        store_dto(tenant)
      end)
    end
  end

  def update_store(owner_id, public_id, attrs) do
    with :ok <- fields(attrs, ["name"]) do
      mutate(owner_id, public_id, "owner.store.updated", fn _owner, tenant, _scope ->
        Tenants.update_tenant(tenant, attrs) |> project_result(&store_dto/1)
      end)
    end
  end

  def update_profile(owner_id, public_id, attrs) do
    with :ok <- fields(attrs, @profile_fields), {:ok, attrs} <- profile_attrs(attrs) do
      mutate(owner_id, public_id, "owner.expertise.updated", fn _, _, scope ->
        with {:ok, profile} <- Tenants.get_or_create_assistant_profile(scope) do
          Tenants.update_assistant_profile(scope, profile, attrs)
          |> project_result(fn _ -> :updated end)
        end
      end)
    end
  end

  def create_organization(owner_id, public_id, attrs) do
    with :ok <- fields(attrs, ~w(name kind)) do
      mutate(owner_id, public_id, "owner.organization.created", fn _, _, _ ->
        Organizations.create_organization(attrs)
        |> project_result(&Map.take(&1, [:public_id, :name, :kind, :status]))
      end)
    end
  end

  def assign_organization(owner_id, public_id, attrs) do
    with :ok <- fields(attrs, ["organization_public_id"]) do
      mutate(owner_id, public_id, "owner.organization.assigned", fn _, _, scope ->
        case Organizations.get_organization_by_public_id(attrs["organization_public_id"]) do
          nil ->
            {:error, :not_found}

          organization ->
            Organizations.assign_tenant(organization, scope) |> project_result(&store_dto/1)
        end
      end)
    end
  end

  def add_origin(owner_id, public_id, attrs) do
    with :ok <- fields(attrs, ["origin"]) do
      mutate(owner_id, public_id, "owner.origin.added", fn _, _, scope ->
        Tenants.add_origin(scope, attrs) |> project_result(&Map.take(&1, [:id, :origin, :status]))
      end)
    end
  end

  def disable_origin(owner_id, public_id, id) do
    with {:ok, id} <- resource_id(id) do
      mutate(owner_id, public_id, "owner.origin.disabled", fn _, _, scope ->
        Tenants.disable_origin(scope, id)
        |> project_result(&Map.take(&1, [:id, :origin, :status]))
      end)
    end
  end

  def create_key(owner_id, public_id, attrs) do
    with :ok <- fields(attrs, ~w(name purpose expires_at)),
         {type, scopes} <- @purposes[attrs["purpose"]],
         {:ok, expiry} <- expiry(attrs["expires_at"]) do
      mutate(owner_id, public_id, "owner.key.created", fn _, _, scope ->
        ApiKeys.create_key(scope, type, %{name: attrs["name"], scopes: scopes, expires_at: expiry})
        |> project_result(fn result ->
          %{key: key_dto(result.api_key), raw_token: result.raw_token}
        end)
      end)
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_request}
    end
  end

  def rotate_key(owner_id, public_id, id) do
    with {:ok, id} <- resource_id(id) do
      mutate(owner_id, public_id, "owner.key.rotated", fn _, _, scope ->
        with {:ok, key} <- locked_key(scope, id),
             true <- usable_key?(key) and is_nil(key.replaced_by_id),
             {:ok, result} <- ApiKeys.rotate_key(scope, key.id, %{name: key.name}) do
          {:ok, %{key: key_dto(result.api_key), raw_token: result.raw_token}}
        else
          {:error, _} = error -> error
          _ -> {:error, :invalid_request}
        end
      end)
    end
  end

  def revoke_key(owner_id, public_id, id) do
    with {:ok, id} <- resource_id(id) do
      mutate(owner_id, public_id, "owner.key.revoked", fn _, _, scope ->
        with {:ok, key} <- locked_key(scope, id) do
          ApiKeys.revoke_key(scope, key.id) |> project_result(fn row -> %{key: key_dto(row)} end)
        end
      end)
    end
  end

  defp authority(owner_id, public_id) when is_binary(public_id) and byte_size(public_id) <= 128 do
    with {:ok, owner} <- authorize_owner(owner_id),
         %Tenant{} = tenant <- Tenants.get_tenant_by_public_id(public_id) do
      {:ok, owner, tenant}
    else
      {:error, _} = error -> error
      _ -> {:error, :not_found}
    end
  end

  defp authority(_, _), do: {:error, :not_found}

  defp mutate(owner_id, public_id, action, fun)
       when is_binary(public_id) and byte_size(public_id) <= 128 do
    Repo.transaction(fn ->
      owner = locked_owner!(owner_id)
      tenant = Repo.one(from(t in Tenant, where: t.public_id == ^public_id, lock: "FOR UPDATE"))
      if is_nil(tenant), do: Repo.rollback(:not_found)
      if tenant.status != "active", do: Repo.rollback(:tenant_inactive)
      value = result!(fun.(owner, tenant, Tenants.scope_for_tenant(tenant)))
      audit!(owner, tenant, action)
      value
    end)
  end

  defp mutate(_, _, _, _), do: {:error, :not_found}

  defp locked_owner!(id) when is_integer(id) and id > 0 do
    owner =
      Repo.one(
        from(u in User,
          where: u.id == ^id and u.status == "active" and u.role == "owner",
          lock: "FOR SHARE"
        )
      )

    if is_nil(owner), do: Repo.rollback(:forbidden)
    owner
  end

  defp locked_owner!(_), do: Repo.rollback(:forbidden)

  defp locked_key(scope, id) do
    case Repo.one(
           from(k in ApiKey,
             where: k.tenant_id == ^scope.tenant_id and k.id == ^id,
             lock: "FOR UPDATE"
           )
         ) do
      nil -> {:error, :not_found}
      key -> if key_purpose(key), do: {:ok, key}, else: {:error, :invalid_request}
    end
  end

  defp result!({:ok, value}), do: value
  defp result!({:error, %Ecto.Changeset{}}), do: Repo.rollback(:validation)
  defp result!({:error, reason}), do: Repo.rollback(reason)
  defp project_result({:ok, value}, fun), do: {:ok, fun.(value)}
  defp project_result({:error, _} = error, _), do: error

  defp audit!(owner, tenant, action) do
    result!(
      Audit.record(owner, action,
        tenant_id: tenant.id,
        target_type: "store",
        target_id: tenant.public_id,
        metadata: %{outcome: "succeeded"}
      )
    )
  end

  defp fields(attrs, allowed) when is_map(attrs) do
    if Map.keys(attrs) -- allowed == [] and
         Enum.all?(attrs, fn {_k, v} -> is_binary(v) and String.valid?(v) end),
       do: :ok,
       else: {:error, :invalid_request}
  end

  defp fields(_, _), do: {:error, :invalid_request}

  defp profile_attrs(attrs) do
    if Enum.all?(attrs, fn {field, value} ->
         if field in ~w(enabled), do: value in ~w(true false), else: byte_size(value) <= 6_000
       end) do
      {:ok,
       Map.new(attrs, fn {field, value} ->
         name = String.to_existing_atom(field)

         cond do
           name in AssistantProfile.array_fields() ->
             {name, String.split(value, ~r/\r?\n/, trim: true)}

           name == :enabled ->
             {name, value == "true"}

           true ->
             {name, value}
         end
       end)}
    else
      {:error, :invalid_request}
    end
  end

  defp expiry(value) when value in [nil, ""], do: {:ok, nil}

  defp expiry(value) when is_binary(value) and byte_size(value) <= 40 do
    case DateTime.from_iso8601(value) do
      {:ok, at, _} ->
        if DateTime.compare(at, DateTime.utc_now()) == :gt,
          do: {:ok, DateTime.truncate(at, :second)},
          else: {:error, :invalid_request}

      _ ->
        {:error, :invalid_request}
    end
  end

  defp expiry(_), do: {:error, :invalid_request}

  defp usable_key?(key),
    do:
      key.status == "active" and
        (is_nil(key.expires_at) or DateTime.compare(key.expires_at, DateTime.utc_now()) == :gt)

  defp key_purpose(key),
    do:
      Enum.find_value(@purposes, fn {purpose, {type, scopes}} ->
        if key.token_type == type and key.scopes == scopes, do: purpose
      end)

  defp key_dto(key) do
    key
    |> Map.take([
      :id,
      :name,
      :token_prefix,
      :status,
      :expires_at,
      :last_used_at,
      :rotated_at,
      :replaced_by_id
    ])
    |> Map.put(:purpose, key_purpose(key))
    |> Map.put(
      :status,
      if(key.status == "active" and not usable_key?(key), do: "expired", else: key.status)
    )
  end

  defp store_dto(tenant) do
    organization = if tenant.organization_id, do: Repo.get(Organization, tenant.organization_id)

    tenant
    |> Map.take([:public_id, :name, :status])
    |> Map.put(
      :organization,
      if(organization, do: Map.take(organization, [:public_id, :name, :status]))
    )
  end

  defp provider_status(scope, "active") do
    scope
    |> Providers.list()
    |> Enum.map(
      &Map.take(&1, [:role, :provider, :auth_mode, :model, :enabled, :state, :access_expires_at])
    )
  end

  defp provider_status(_, _), do: []

  defp connection_status(scope) do
    Repo.all(
      from(c in ConnectionSetting,
        where: c.tenant_id == ^scope.tenant_id,
        order_by: [desc: c.id],
        limit: 100,
        select: map(c, [:id, :name, :provider, :status, :last_checked_at])
      )
    )
    |> Enum.map(fn row ->
      configured = Ecommerce.connection_credential_configured?(scope, row.id)
      row |> Map.delete(:id) |> Map.put(:credential_configured, configured)
    end)
  end

  defp descending_page(query, 0),
    do: query |> order_by([r], desc: r.id) |> limit(51) |> Repo.all() |> page()

  defp descending_page(query, before_id),
    do: query |> where([r], r.id < ^before_id) |> descending_page(0)

  defp page(rows) do
    records = Enum.take(rows, 50)

    next =
      if length(rows) > 50, do: records |> List.last() |> Map.fetch!(:id) |> Integer.to_string()

    {records, next}
  end

  defp resource_id(value) do
    case cursor(value) do
      {:ok, id} when id > 0 -> {:ok, id}
      _ -> {:error, :not_found}
    end
  end

  defp cursor(nil), do: {:ok, 0}

  defp cursor(value) when is_binary(value) and byte_size(value) <= 20 do
    case Integer.parse(value) do
      {id, ""} when id >= 0 and id <= 9_223_372_036_854_775_807 -> {:ok, id}
      _ -> {:error, :invalid_request}
    end
  end

  defp cursor(_), do: {:error, :invalid_request}
end
