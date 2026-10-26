defmodule AgenticAssistantPlatformVe.Providers do
  @moduledoc """
  Tenant provider configuration for trusted domain operations.

  Connection mutations are privileged local operator operations, with no HTTP
  callers. A widget token or caller-supplied tenant identifier grants no access.
  Each operation reloads current tenant ownership/status. Public results contain
  safe status fields; only Credentials decrypts the stored authority.
  """
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Providers.{Connection, Credentials}
  alias AgenticAssistantPlatformVe.Providers.Workers.RefreshWorker
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.{Scope, Tenant}

  @private [log: false, telemetry_event: nil]
  @safe [
    :id,
    :tenant_id,
    :role,
    :provider,
    :auth_mode,
    :model,
    :enabled,
    :state,
    :generation,
    :access_expires_at,
    :last_error,
    :refreshed_at,
    :account_fingerprint
  ]

  def connect(%Scope{} = scope, attrs, credentials) do
    Repo.transaction(
      fn ->
        lock_tenant!(scope)
        attrs = normalize_attrs(attrs)

        exists? =
          Repo.exists?(
            from(c in Connection,
              where: c.tenant_id == ^scope.tenant_id and c.role == ^attrs.role
            ),
            @private
          )

        if exists?, do: Repo.rollback(:already_connected)

        connection = %Connection{id: Ecto.UUID.generate(), tenant_id: scope.tenant_id}
        save!(connection, attrs, credentials, 1)
      end,
      @private
    )
  rescue
    _ -> {:error, :invalid_connection}
  end

  def reconnect(%Scope{} = scope, id, attrs, credentials) do
    Repo.transaction(
      fn ->
        lock_tenant!(scope)
        connection = owned!(scope, id)

        attrs =
          connection
          |> Map.take([:role, :auth_mode, :model, :enabled])
          |> Map.merge(Map.take(attrs, [:auth_mode, :model, :enabled]))
          |> normalize_attrs()

        save!(connection, attrs, credentials, connection.generation + 1)
      end,
      @private
    )
  rescue
    _ -> {:error, :invalid_connection}
  end

  def set_enabled(%Scope{} = scope, id, enabled) when is_boolean(enabled) do
    Repo.transaction(
      fn ->
        lock_tenant!(scope)
        connection = owned!(scope, id)

        if enabled and connection.state in ["refresh_uncertain", "reconnect_required"],
          do: Repo.rollback(:reconnect_required)

        if connection.enabled == enabled,
          do: safe(connection),
          else: change_enabled!(connection, enabled)
      end,
      @private
    )
  rescue
    _ -> {:error, :invalid_connection}
  end

  def get(%Scope{} = scope, id) do
    with :ok <- active_scope(scope),
         {:ok, row} <- fetch_active(scope.tenant_id, id),
         do: {:ok, safe(row)}
  end

  def list(%Scope{} = scope) do
    case active_scope(scope) do
      :ok ->
        Repo.all(
          from(c in Connection, where: c.tenant_id == ^scope.tenant_id, order_by: c.role),
          @private
        )
        |> Enum.map(&safe/1)

      _ ->
        []
    end
  end

  @doc "Returns a usable tenant-owned model reference without decrypting credentials."
  def model(%Scope{} = scope, role) when role in [:primary, :fallback] do
    with :ok <- active_scope(scope) do
      role = Atom.to_string(role)

      query =
        from c in Connection,
          where:
            c.tenant_id == ^scope.tenant_id and c.role == ^role and c.enabled and
              c.state == "ready" and
              (c.auth_mode != "oauth" or not is_nil(c.account_fingerprint)),
          select: {c.id, c.provider, c.auth_mode, c.model}

      case Repo.one(query, @private) do
        {id, provider, auth_mode, model} when provider in ["openai", "openrouter"] ->
          {:ok,
           %AgenticAssistantPlatformVe.Providers.Model{
             tenant_id: scope.tenant_id,
             connection_id: id,
             provider: Credentials.provider(%{provider: provider, auth_mode: auth_mode}),
             model: model
           }}

        _ ->
          {:error, :not_found}
      end
    end
  end

  def model(_scope, _role), do: {:error, :forbidden}

  @doc false
  def fetch_active(tenant_id, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        query =
          from c in Connection,
            join: t in Tenant,
            on: c.tenant_id == t.id,
            where: c.tenant_id == ^tenant_id and c.id == ^id and t.status == "active"

        case Repo.one(query, @private) do
          nil -> {:error, :not_found}
          row -> {:ok, row}
        end

      _ ->
        {:error, :not_found}
    end
  end

  @doc false
  def safe(row) do
    result = Map.take(row, @safe)

    if row.auth_mode == "oauth" and is_nil(row.account_fingerprint) and row.state == "ready",
      do: %{result | state: "verification_required"},
      else: result
  end

  defp save!(connection, attrs, credentials, generation) do
    mode = attrs.auth_mode
    identity = connection |> Map.merge(attrs) |> Map.put(:generation, generation)

    with {:ok, normalized} <- Credentials.normalize(mode, credentials),
         {:ok, ciphertext} <- Credentials.encrypt(identity, normalized) do
      changes =
        Map.merge(attrs, %{
          encrypted_credentials: ciphertext,
          generation: generation,
          access_expires_at: Credentials.expiry(mode, normalized),
          state: "ready",
          lease_id: nil,
          lease_expires_at: nil,
          last_error: nil,
          account_fingerprint: nil,
          refreshed_at: nil
        })

      case Repo.insert_or_update(Connection.changeset(connection, changes), @private) do
        {:ok, row} ->
          :ok = RefreshWorker.schedule(row)
          safe(row)

        {:error, _} ->
          Repo.rollback(:invalid_connection)
      end
    else
      _ -> Repo.rollback(:invalid_credentials)
    end
  end

  defp change_enabled!(connection, enabled) do
    generation = connection.generation + 1
    {:ok, secret} = Credentials.decrypt(connection, connection.encrypted_credentials)
    {:ok, ciphertext} = Credentials.encrypt(%{connection | generation: generation}, secret)
    interrupted? = connection.state == "refreshing"

    changes = %{
      enabled: enabled,
      generation: generation,
      encrypted_credentials: ciphertext,
      state: if(interrupted?, do: "refresh_uncertain", else: connection.state),
      last_error: if(interrupted?, do: "disabled_during_refresh", else: connection.last_error),
      lease_id: nil,
      lease_expires_at: nil
    }

    case Repo.update(Connection.changeset(connection, changes), @private) do
      {:ok, row} ->
        :ok = RefreshWorker.schedule(row)
        safe(row)

      {:error, _} ->
        Repo.rollback(:invalid_connection)
    end
  end

  defp normalize_attrs(attrs) do
    role = Map.get(attrs, :role)
    mode = Map.get(attrs, :auth_mode)

    if role not in ["primary", "fallback"] or mode not in ["oauth", "api_key"] or
         (role == "fallback" and mode != "api_key"),
       do: Repo.rollback(:invalid_connection)

    %{
      role: role,
      provider: if(role == "primary", do: "openai", else: "openrouter"),
      auth_mode: mode,
      model: Map.get(attrs, :model),
      enabled: Map.get(attrs, :enabled, role == "primary")
    }
  end

  defp active_scope(scope) do
    if Scope.active?(scope) and
         Repo.exists?(
           from(t in Tenant,
             where:
               t.id == ^scope.tenant_id and t.public_id == ^scope.tenant_public_id and
                 t.status == "active"
           ),
           @private
         ), do: :ok, else: {:error, :forbidden}
  end

  defp lock_tenant!(scope) do
    if not Scope.active?(scope), do: Repo.rollback(:forbidden)

    query =
      from t in Tenant,
        where:
          t.id == ^scope.tenant_id and t.public_id == ^scope.tenant_public_id and
            t.status == "active",
        lock: "FOR UPDATE"

    if is_nil(Repo.one(query, @private)), do: Repo.rollback(:forbidden)
  end

  defp owned!(scope, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         row when not is_nil(row) <-
           Repo.one(
             from(c in Connection,
               where: c.tenant_id == ^scope.tenant_id and c.id == ^id,
               lock: "FOR UPDATE"
             ),
             @private
           ) do
      row
    else
      _ -> Repo.rollback(:not_found)
    end
  end
end
