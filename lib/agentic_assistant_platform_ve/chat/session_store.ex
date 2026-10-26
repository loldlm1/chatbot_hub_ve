defmodule AgenticAssistantPlatformVe.Chat.SessionStore do
  @moduledoc "Tenant-only conversation storage; mutations lock tenant then session."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Tenants}
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Tenants.{Scope, Tenant, TenantOrigin}
  @private [log: false, telemetry_event: nil, timeout: 3_000]

  def start_session(%Scope{} = scope, attrs \\ %{}) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope),
         {:ok, origin} <- allowed_origin(scope, Map.get(attrs, :origin)) do
      now = utc_now()

      %Session{}
      |> Session.create_changeset(%{
        tenant_id: scope.tenant_id,
        origin: origin,
        capability_digest: Map.get(attrs, :capability_digest),
        last_seen_at: now,
        expires_at: expires_at(now)
      })
      |> Repo.insert(@private)
    end
  end

  def get(%Scope{} = scope, id), do: fetch(scope, :id, id)
  def get_by_public_id(%Scope{} = scope, id), do: fetch(scope, :public_id, id)

  def resume(scope, public_id, _attrs \\ %{}) do
    with_locked(scope, public_id, fn session ->
      session |> Ecto.Changeset.change(last_seen_at: utc_now()) |> Repo.update!(@private)
    end)
  end

  def resume_widget(scope, public_id, origin) do
    with_locked(scope, public_id, fn session ->
      require_origin!(scope, session, origin)
      session
    end)
  end

  def close(scope, public_id) do
    with_locked(scope, public_id, fn session ->
      session |> Ecto.Changeset.change(status: "closed") |> Repo.update!(@private)
    end)
  end

  def with_locked(%Scope{} = scope, identity, fun) do
    lock_session(scope, identity, fun, true)
  end

  @doc "Internal terminal settlement only; ownership is still freshly locked after suspension/expiry."
  def settle_locked(%Scope{} = scope, identity, fun) do
    lock_session(scope, identity, fun, false)
  end

  defp lock_session(scope, identity, fun, active?) do
    Repo.transaction(
      fn ->
        if active?, do: lock_tenant!(scope), else: lock_owned_tenant!(scope)
        query = from s in Session, where: s.tenant_id == ^scope.tenant_id, lock: "FOR UPDATE"

        query =
          if is_integer(identity),
            do: where(query, [s], s.id == ^identity),
            else: where(query, [s], s.public_id == ^identity)

        session = Repo.one(query, @private) || Repo.rollback(:not_found)

        case if(active?, do: ensure_active(session), else: {:ok, session}) do
          {:ok, _} -> fun.(session)
          {:error, reason} -> Repo.rollback(reason)
        end
      end,
      @private
    )
  end

  defp lock_owned_tenant!(scope) do
    case Repo.one(
           from(t in Tenant,
             where: t.id == ^scope.tenant_id and t.public_id == ^scope.tenant_public_id,
             lock: "FOR SHARE"
           ),
           @private
         ) do
      %Tenant{} -> :ok
      _ -> Repo.rollback(:not_found)
    end
  end

  def lock_tenant!(scope) do
    # Recheck the full identity while holding a share lock through commit. A
    # concurrent suspension cannot slip between acceptance and persistence.
    with {:ok, _} <- Tenants.ensure_active_scope(scope),
         %Tenant{status: "active"} <-
           Repo.one(
             from(t in Tenant,
               where: t.id == ^scope.tenant_id and t.public_id == ^scope.tenant_public_id,
               lock: "FOR SHARE"
             ),
             @private
           ) do
      :ok
    else
      {:error, reason} -> Repo.rollback(reason)
      _ -> Repo.rollback(:tenant_inactive)
    end
  end

  def require_origin!(scope, session, origin) do
    case allowed_origin(scope, origin) do
      {:ok, normalized} when normalized == session.origin -> :ok
      _ -> Repo.rollback(:origin_not_allowed)
    end
  end

  def ensure_tenant(scope, %Session{tenant_id: tenant}) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope) do
      if tenant == scope.tenant_id, do: :ok, else: {:error, :not_found}
    end
  end

  def ensure_scope(scope, session), do: ensure_tenant(scope, session)
  def ensure_origin(%Session{origin: origin}, origin), do: :ok
  def ensure_origin(_, _), do: {:error, :origin_not_allowed}

  def ensure_active(%Session{status: "active", expires_at: %DateTime{} = expiry} = session) do
    if DateTime.compare(expiry, utc_now()) == :gt,
      do: {:ok, session},
      else: {:error, :session_expired}
  end

  def ensure_active(%Session{status: "closed"}), do: {:error, :session_closed}
  def ensure_active(_), do: {:error, :session_expired}

  def expires_at(now), do: DateTime.add(now, 7, :day)
  def retention_until(now), do: expires_at(now)
  def utc_now, do: DateTime.utc_now(:second)

  defp fetch(scope, key, id) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope) do
      now = utc_now()

      Repo.one(
        from(s in Session,
          where:
            s.tenant_id == ^scope.tenant_id and
              field(s, ^key) == ^id and s.status == "active" and s.expires_at > ^now
        ),
        @private
      )
    else
      _ -> nil
    end
  end

  defp allowed_origin(scope, origin) do
    with {:ok, normalized} <- TenantOrigin.normalize_origin(origin),
         true <- Tenants.origin_allowed?(scope, normalized) do
      {:ok, normalized}
    else
      _ -> {:error, :origin_not_allowed}
    end
  end
end
