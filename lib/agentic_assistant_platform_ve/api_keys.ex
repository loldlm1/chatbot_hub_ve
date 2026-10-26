defmodule AgenticAssistantPlatformVe.ApiKeys do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.ApiKeys.TokenCrypto
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @key_collision_attempts 3

  def list_keys(%Scope{} = scope, opts \\ []) do
    ApiKey
    |> where([key], key.tenant_id == ^scope.tenant_id)
    |> filter_keys(opts)
    |> order_by([key], asc: key.name)
    |> Repo.all()
  end

  def get_key(%Scope{} = scope, id) do
    Repo.get_by(ApiKey, id: id, tenant_id: scope.tenant_id)
  end

  def create_key(%Scope{} = scope, token_type, attrs \\ %{}) do
    with {:ok, token_type} <- TokenCrypto.normalize_token_type(token_type) do
      attrs = attrs_with_default_scopes(attrs, token_type)
      do_create_key(scope.tenant_id, token_type, attrs, @key_collision_attempts)
    end
  end

  def verify_token(raw_token, expected_type, required_scopes \\ []) do
    with {:ok, expected_type} <- TokenCrypto.normalize_token_type(expected_type),
         {:ok, parsed_type} <- TokenCrypto.parse_token_type(raw_token),
         :ok <- ensure_token_type(parsed_type, expected_type),
         token_digest <- TokenCrypto.digest_token(raw_token),
         {:ok, api_key} <- fetch_key_by_digest(token_digest),
         :ok <- compare_digest(api_key, token_digest),
         :ok <- ensure_key_usable(api_key),
         :ok <- ensure_scopes(api_key, required_scopes),
         {:ok, scope} <- scope_for_key(api_key),
         {:ok, updated_key} <- touch_last_used(api_key) do
      {:ok, %{api_key: updated_key, scope: scope}}
    end
  end

  def verify_widget_token(tenant_public_id, raw_token, origin, required_scopes \\ ["widget:chat"]) do
    with {:ok, expected_scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         {:ok, expected_scope} <- Tenants.ensure_active_scope(expected_scope),
         :ok <- ensure_origin_allowed(expected_scope, origin),
         {:ok, %{api_key: api_key, scope: token_scope}} <-
           verify_token(raw_token, "widget", required_scopes),
         :ok <- ensure_same_tenant(expected_scope, token_scope) do
      {:ok, %{api_key: api_key, scope: token_scope}}
    end
  end

  def revoke_key(%Scope{} = scope, id) do
    case get_key(scope, id) do
      %ApiKey{} = api_key ->
        api_key
        |> ApiKey.lifecycle_changeset(%{status: "revoked", revoked_at: utc_now()})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def rotate_key(%Scope{} = scope, id, attrs \\ %{}) do
    case get_key(scope, id) do
      %ApiKey{} = api_key -> rotate_existing_key(api_key, attrs)
      nil -> {:error, :not_found}
    end
  end

  def default_scopes(token_type) do
    with {:ok, token_type} <- TokenCrypto.normalize_token_type(token_type) do
      {:ok, ApiKey.allowed_scopes(token_type)}
    end
  end

  defp rotate_existing_key(%ApiKey{} = api_key, attrs) do
    attrs =
      attrs
      |> Map.new()
      |> Map.put_new(:name, api_key.name <> " replacement")
      |> Map.put_new(:scopes, api_key.scopes)
      |> Map.put_new(:expires_at, api_key.expires_at)
      |> Map.put_new(:metadata, api_key.metadata || %{})

    with {:ok, token_data} <- TokenCrypto.generate_token(api_key.token_type) do
      replacement_changeset =
        %ApiKey{
          tenant_id: api_key.tenant_id,
          token_type: api_key.token_type,
          token_prefix: token_data.token_prefix,
          token_digest: token_data.token_digest,
          status: "active"
        }
        |> ApiKey.create_changeset(attrs)

      Repo.transaction(fn ->
        with {:ok, replacement} <- Repo.insert(replacement_changeset),
             {:ok, rotated_key} <-
               api_key
               |> ApiKey.lifecycle_changeset(%{
                 rotated_at: utc_now(),
                 replaced_by_id: replacement.id
               })
               |> Repo.update() do
          %{replacement: replacement, rotated_key: rotated_key}
        else
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)
      |> case do
        {:ok, %{replacement: replacement, rotated_key: rotated_key}} ->
          {:ok,
           %{api_key: replacement, raw_token: token_data.raw_token, replaced_key: rotated_key}}

        {:error, value} ->
          {:error, value}
      end
    end
  end

  defp do_create_key(_tenant_id, _token_type, _attrs, 0), do: {:error, :token_collision}

  defp do_create_key(tenant_id, token_type, attrs, attempts) do
    with {:ok, token_data} <- TokenCrypto.generate_token(token_type) do
      %ApiKey{
        tenant_id: tenant_id,
        token_type: token_type,
        token_prefix: token_data.token_prefix,
        token_digest: token_data.token_digest,
        status: "active"
      }
      |> ApiKey.create_changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, api_key} ->
          {:ok, %{api_key: api_key, raw_token: token_data.raw_token}}

        {:error, changeset} = error ->
          if token_collision?(changeset) and attempts > 1 do
            do_create_key(tenant_id, token_type, attrs, attempts - 1)
          else
            error
          end
      end
    end
  end

  defp attrs_with_default_scopes(attrs, token_type) do
    attrs = Map.new(attrs)

    if Map.has_key?(attrs, :scopes) or Map.has_key?(attrs, "scopes") do
      attrs
    else
      Map.put(attrs, :scopes, ApiKey.allowed_scopes(token_type))
    end
  end

  defp fetch_key_by_digest(token_digest) do
    case Repo.get_by(ApiKey, token_digest: token_digest) do
      %ApiKey{} = api_key -> {:ok, Repo.preload(api_key, :tenant)}
      nil -> {:error, :invalid_token}
    end
  end

  defp compare_digest(%ApiKey{} = api_key, token_digest) do
    if TokenCrypto.secure_compare(api_key.token_digest, token_digest) do
      :ok
    else
      {:error, :invalid_token}
    end
  end

  defp ensure_token_type(type, type), do: :ok
  defp ensure_token_type(_parsed_type, _expected_type), do: {:error, :wrong_type}

  defp ensure_key_usable(%ApiKey{status: "revoked"}), do: {:error, :revoked}

  defp ensure_key_usable(%ApiKey{expires_at: %DateTime{} = expires_at}) do
    if DateTime.compare(expires_at, utc_now()) == :gt do
      :ok
    else
      {:error, :expired}
    end
  end

  defp ensure_key_usable(%ApiKey{status: "active"}), do: :ok
  defp ensure_key_usable(_api_key), do: {:error, :invalid_token}

  defp ensure_scopes(%ApiKey{} = api_key, required_scopes) do
    required_scopes =
      required_scopes
      |> List.wrap()
      |> Enum.map(&to_string/1)

    if MapSet.subset?(MapSet.new(required_scopes), MapSet.new(api_key.scopes)) do
      :ok
    else
      {:error, :insufficient_scope}
    end
  end

  defp scope_for_key(%ApiKey{tenant: tenant}) do
    tenant
    |> Tenants.scope_for_tenant()
    |> Tenants.ensure_active_scope()
  end

  defp ensure_origin_allowed(_scope, origin) when origin in [nil, ""],
    do: {:error, :origin_not_allowed}

  defp ensure_origin_allowed(%Scope{} = scope, origin) do
    if Tenants.origin_allowed?(scope, origin) do
      :ok
    else
      {:error, :origin_not_allowed}
    end
  end

  defp ensure_same_tenant(%Scope{} = expected_scope, %Scope{} = token_scope) do
    if expected_scope.tenant_id == token_scope.tenant_id do
      :ok
    else
      {:error, :invalid_token}
    end
  end

  defp touch_last_used(%ApiKey{} = api_key) do
    api_key
    |> ApiKey.lifecycle_changeset(%{last_used_at: utc_now()})
    |> Repo.update()
  end

  defp filter_keys(query, opts) do
    Enum.reduce(opts, query, fn
      {:token_type, token_type}, query -> where(query, [key], key.token_type == ^token_type)
      {:status, status}, query -> where(query, [key], key.status == ^status)
      {_key, _value}, query -> query
    end)
  end

  defp token_collision?(changeset), do: Keyword.has_key?(changeset.errors, :token_digest)

  defp utc_now, do: DateTime.utc_now(:second)
end
