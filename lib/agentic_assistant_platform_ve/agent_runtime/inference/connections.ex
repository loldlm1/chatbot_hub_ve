defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections do
  @moduledoc "Scoped provider registrations; owner mutations revalidate the persisted session."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Accounts, Repo}
  alias AgenticAssistantPlatformVe.Accounts.{User, UserToken}
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Organizations.Organization

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    ProviderConnection,
    OAuthAttempt,
    ModelCatalog,
    OpenAIOAuth
  }

  @allow_test_credentials Application.compile_env(
                            :agentic_assistant_platform_ve,
                            :allow_provider_test_credentials,
                            false
                          )

  defmodule OwnerSession do
    @moduledoc false
    @derive {Inspect, only: [:owner_id]}
    defstruct [:owner_id, :session_id, :digest]
  end

  defmodule OAuthClaim do
    @moduledoc false
    @derive {Inspect, only: [:attempt_id]}
    defstruct [
      :attempt_id,
      :owner,
      :scope,
      :authorization,
      :client_id,
      :code,
      :connection_id,
      :connection_version
    ]
  end

  defmodule RefreshClaim do
    @moduledoc false
    @derive {Inspect, only: [:connection_id]}
    defstruct [:connection_id, :scope, :version, :lease, :credentials, :owner, :job_id]
  end

  @doc false
  def snapshot(ref, scope, id) when is_integer(id) and id > 0 do
    owner_transaction(ref, scope, fn attrs ->
      connection = Repo.one(from(c in scope_query(attrs), where: c.id == ^id), log: false)

      if is_nil(connection) or connection.status in ["disabled", "reauthorization_required"] or
           is_nil(connection.encrypted_credentials),
         do: Repo.rollback(:provider_unavailable)

      connection
    end)
  end

  def snapshot(_, _, _), do: {:error, :not_found}

  @doc false
  def configure(ref, scope, id, version, fun)
      when is_integer(id) and id > 0 and is_function(fun, 1) do
    owner_transaction(ref, scope, fn attrs ->
      connection =
        Repo.one(from(c in scope_query(attrs), where: c.id == ^id, lock: "FOR UPDATE"),
          log: false
        )

      unless connection && connection.auth_version == version &&
               connection.status not in ["disabled", "reauthorization_required"],
             do: Repo.rollback(:stale_provider_registration)

      case fun.(connection) do
        {:ok, changes} -> persist!(connection, changes) |> public()
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc "Creates a server-private reference from an authenticated owner session."
  def owner_session(token) do
    with %User{} = owner <- Accounts.get_user_by_session_token(token),
         {:ok, decoded} <- Base.url_decode64(token, padding: false),
         digest = UserToken.hash_token(decoded),
         %UserToken{} = session <-
           Repo.one(
             from(s in UserToken,
               where:
                 s.token == ^digest and s.accounts_user_id == ^owner.id and s.context == "session"
             ),
             log: false
           ) do
      {:ok, %OwnerSession{owner_id: owner.id, session_id: session.id, digest: digest}}
    else
      _other -> {:error, :unauthorized}
    end
  end

  @doc "Lists only non-secret status projections for the selected owner scope."
  def list(ref, scope) do
    owner_transaction(ref, scope, fn attrs ->
      attrs |> scope_query() |> Repo.all(log: false) |> Enum.map(&public/1)
    end)
  end

  @doc "Explicitly configures an API key; this never performs an OAuth billing switch."
  def put_api_key(ref, scope, provider, key)
      when provider in [:openai, :openrouter] and is_binary(key) and byte_size(key) in 1..16_384 do
    owner_transaction(ref, scope, fn attrs ->
      require_private_key!()
      unless safe_key?(key), do: Repo.rollback(:invalid_provider_configuration)
      connection = fetch_locked(attrs, to_string(provider)) || struct(ProviderConnection, attrs)

      attrs = %{
        provider: to_string(provider),
        auth_mode: "api_key",
        encrypted_credentials: Jason.encode!(%{"api_key" => key}),
        status: "pending_proof",
        auth_version: connection.auth_version + if(connection.id, do: 1, else: 0),
        subject_digest: nil,
        catalog: %{},
        selections: %{},
        proofs: %{},
        expires_at: nil,
        refresh_lease: nil,
        refresh_until: nil
      }

      persist!(connection, attrs) |> public()
    end)
  end

  def put_api_key(_, _, _, _), do: {:error, :invalid_provider_configuration}

  @doc "Disconnects only the matching scoped connection and fences late writes."
  def disconnect(ref, scope, id) when is_integer(id) and id > 0 do
    owner_transaction(ref, scope, fn attrs ->
      connection =
        Repo.one(from(c in scope_query(attrs), where: c.id == ^id, lock: "FOR UPDATE"),
          log: false
        )

      if is_nil(connection), do: Repo.rollback(:not_found)

      persist!(connection, %{
        status: "disabled",
        auth_version: connection.auth_version + 1,
        encrypted_credentials: nil,
        subject_digest: nil,
        proofs: %{},
        catalog: %{},
        selections: %{},
        expires_at: nil,
        refresh_lease: nil,
        refresh_until: nil
      })
      |> public()
    end)
  end

  def disconnect(_, _, _), do: {:error, :not_found}

  @doc "Starts a fresh expiring OAuth registration, bound to this session and scope."
  def begin_oauth(%OwnerSession{} = ref, scope, callback) do
    owner_transaction(ref, scope, fn attrs ->
      require_private_key!()
      host_id = host_id!()
      connection = fetch_locked(attrs, "openai")

      credentials =
        if connection && connection.encrypted_credentials,
          do: Jason.decode!(connection.encrypted_credentials),
          else: %{}

      options = if credentials["client_id"], do: [client_id: credentials["client_id"]], else: []

      authorization =
        case OpenAIOAuth.authorization_request(host_id, callback, options) do
          {:ok, authorization} -> authorization
          {:error, reason} -> Repo.rollback(reason)
        end

      payload =
        authorization
        |> Map.from_struct()
        |> Map.delete(:url)
        |> Map.update!(:expires_at, &DateTime.to_iso8601/1)

      %OAuthAttempt{}
      |> Ecto.Changeset.change(
        Map.merge(attrs, %{
          owner_id: ref.owner_id,
          session_id: ref.session_id,
          connection_id: connection && connection.id,
          connection_version: connection && connection.auth_version,
          state_digest: hash(authorization.state),
          encrypted_payload: Jason.encode!(payload),
          expires_at: authorization.expires_at
        })
      )
      |> Repo.insert!(log: false)

      %{authorize_url: authorization.url, expires_at: authorization.expires_at}
    end)
  end

  def begin_oauth(_, _, _), do: {:error, :unauthorized}

  @doc "Atomically consumes a callback using only persisted authority, before network exchange."
  def claim_oauth_callback(%{"state" => state} = params)
      when is_binary(state) and byte_size(state) <= 256 do
    Repo.transaction(
      fn ->
        hint =
          Repo.one(
            from(a in OAuthAttempt,
              where:
                a.state_digest == ^hash(state) and a.status == "pending" and a.expires_at > ^now()
            ),
            log: false
          )

        if is_nil(hint), do: Repo.rollback(:invalid_oauth_callback)
        session = Repo.get(UserToken, hint.session_id, log: false)

        ref = %OwnerSession{
          owner_id: hint.owner_id,
          session_id: hint.session_id,
          digest: session && session.token
        }

        authorize!(ref)

        scope =
          if hint.tenant_id,
            do: {:tenant, hint.tenant_id},
            else: {:organization, hint.organization_id}

        active_scope!(scope)

        attempt =
          Repo.one(
            from(a in OAuthAttempt,
              where:
                a.id == ^hint.id and a.state_digest == ^hash(state) and a.status == "pending" and
                  a.expires_at > ^now(),
              lock: "FOR UPDATE"
            ),
            log: false
          )

        unless attempt && attempt.owner_id == ref.owner_id && attempt.session_id == ref.session_id &&
                 attempt.tenant_id == hint.tenant_id &&
                 attempt.organization_id == hint.organization_id,
               do: Repo.rollback(:invalid_oauth_callback)

        authorization = decode_authorization!(attempt.encrypted_payload)

        case OpenAIOAuth.validate_callback(authorization, params) do
          {:ok, client_id, code} ->
            attempt |> Ecto.Changeset.change(status: "exchanging") |> Repo.update!(log: false)

            %OAuthClaim{
              attempt_id: attempt.id,
              owner: ref,
              scope: scope,
              authorization: authorization,
              client_id: client_id,
              code: code,
              connection_id: attempt.connection_id,
              connection_version: attempt.connection_version
            }

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end,
      log: false
    )
  end

  def claim_oauth_callback(_), do: {:error, :invalid_oauth_callback}

  @doc false
  def finish_oauth(%OAuthClaim{} = claim, grant, identity) do
    owner_transaction(claim.owner, claim.scope, fn attrs ->
      require_private_key!()
      connection = fetch_locked(attrs, "openai")

      unless (connection && connection.id) == claim.connection_id and
               (connection && connection.auth_version) == claim.connection_version,
             do: Repo.rollback(:stale_provider_registration)

      attempt =
        Repo.one(
          from(a in OAuthAttempt,
            where:
              a.id == ^claim.attempt_id and a.status == "exchanging" and
                a.owner_id == ^claim.owner.owner_id and a.session_id == ^claim.owner.session_id and
                a.expires_at > ^now(),
            lock: "FOR UPDATE"
          ),
          log: false
        )

      unless attempt, do: Repo.rollback(:invalid_oauth_callback)
      credentials = Map.put(grant.credentials, "subject", identity.subject)

      if connection && connection.subject_digest &&
           connection.subject_digest != hash(identity.issuer <> "\0" <> identity.subject),
         do: Repo.rollback(:invalid_openai_identity)

      connection = connection || struct(ProviderConnection, attrs)

      connection =
        persist!(connection, %{
          provider: "openai",
          auth_mode: "oauth",
          status: "pending_proof",
          encrypted_credentials: Jason.encode!(credentials),
          expires_at: grant.expires_at,
          subject_digest: hash(identity.issuer <> "\0" <> identity.subject),
          auth_version: connection.auth_version + if(connection.id, do: 1, else: 0),
          catalog: %{},
          selections: %{},
          proofs: %{},
          refresh_lease: nil,
          refresh_until: nil
        })

      attempt
      |> Ecto.Changeset.change(status: "completed", encrypted_payload: "{}")
      |> Repo.update!(log: false)

      public(connection)
    end)
  end

  @doc false
  def reject_oauth(%OAuthClaim{} = claim) do
    Repo.update_all(
      from(a in OAuthAttempt, where: a.id == ^claim.attempt_id and a.status == "exchanging"),
      [set: [status: "rejected", encrypted_payload: "{}"]],
      log: false
    )

    :ok
  end

  @doc false
  def claim_refresh(scope), do: claim_refresh(nil, scope, nil, nil)

  @doc false
  def claim_refresh(ref, scope, id, version) do
    result =
      Repo.transaction(
        fn ->
          refresh_owner!(ref)
          attrs = active_scope!(scope)
          connection = fetch_locked(attrs, "openai")
          # Session time can expire while waiting for scope/connection locks.
          refresh_owner!(ref)

          unless is_nil(ref) or
                   (connection && connection.id == id && connection.auth_version == version),
                 do: Repo.rollback(:stale_provider_registration)

          unless connection && connection.auth_mode == "oauth" &&
                   connection.status in ["ready", "pending_proof"] &&
                   connection.encrypted_credentials,
                 do: Repo.rollback(:reauthorization_required)

          cond do
            connection.refresh_lease && expired_refresh?(connection) ->
              expire_refresh!(connection)
              :reauthorization_required

            connection.refresh_lease ->
              Repo.rollback(:refresh_in_progress)

            true ->
              lease = Ecto.UUID.generate()

              persist!(connection, %{
                refresh_lease: lease,
                # Refresh and optional JWKS each have bounded connect/receive timeouts.
                refresh_until: DateTime.add(DateTime.utc_now(), 60)
              })

              %RefreshClaim{
                connection_id: connection.id,
                scope: scope,
                version: connection.auth_version,
                lease: lease,
                credentials: Jason.decode!(connection.encrypted_credentials),
                owner: ref
              }
          end
        end,
        log: false
      )

    case result do
      {:ok, :reauthorization_required} -> {:error, :reauthorization_required}
      other -> other
    end
  end

  defp refresh_owner!(nil), do: :ok
  defp refresh_owner!(ref), do: authorize!(ref)

  defp expired_refresh?(connection),
    do:
      is_nil(connection.refresh_until) or
        DateTime.compare(connection.refresh_until, DateTime.utc_now()) != :gt

  defp expire_refresh!(connection),
    do:
      persist!(connection, %{
        status: "reauthorization_required",
        encrypted_credentials: nil,
        proofs: %{},
        auth_version: connection.auth_version + 1,
        refresh_lease: nil,
        refresh_until: nil
      })

  @doc false
  def finish_refresh(%RefreshClaim{} = claim, result) do
    Repo.transaction(
      fn ->
        refresh_owner!(claim.owner)
        attrs = active_scope!(claim.scope)
        connection = fetch_locked(attrs, "openai")
        refresh_owner!(claim.owner)

        unless connection && connection.id == claim.connection_id &&
                 connection.auth_version == claim.version &&
                 connection.refresh_lease == claim.lease,
               do: Repo.rollback(:stale_provider_registration)

        lock_refresh_job!(claim, connection)
        refresh_owner!(claim.owner)
        result = if expired_refresh?(connection), do: {:error, :expired_refresh}, else: result

        case result do
          {:ok, grant} ->
            persist!(connection, %{
              encrypted_credentials: Jason.encode!(grant.credentials),
              expires_at: grant.expires_at,
              status: "pending_proof",
              proofs: %{},
              auth_version: connection.auth_version + 1,
              refresh_lease: nil,
              refresh_until: nil
            })
            |> record_refresh_version!(claim)
            |> public()

          {:error, _} ->
            persist!(connection, %{
              status: "reauthorization_required",
              encrypted_credentials: nil,
              proofs: %{},
              auth_version: connection.auth_version + 1,
              refresh_lease: nil,
              refresh_until: nil
            })

            :reauthorization_required
        end
      end,
      log: false
    )
  end

  defp lock_refresh_job!(%RefreshClaim{job_id: nil}, _connection), do: :ok

  defp lock_refresh_job!(claim, connection) do
    query = refresh_job_query(claim, connection)

    unless Repo.one(from(j in query, select: j.id, lock: "FOR UPDATE"), log: false),
      do: Repo.rollback(:provider_refresh_unavailable)

    :ok
  end

  defp record_refresh_version!(connection, %RefreshClaim{job_id: nil}), do: connection

  defp record_refresh_version!(connection, %RefreshClaim{} = claim) do
    metadata = %{"completed_version" => connection.auth_version}

    query =
      from(j in refresh_job_query(claim, connection),
        update: [set: [meta: fragment("? || ?", j.meta, type(^metadata, :map))]]
      )

    unless match?({1, _}, Repo.update_all(query, [], log: false)),
      do: Repo.rollback(:provider_refresh_unavailable)

    connection
  end

  defp refresh_job_query(%RefreshClaim{owner: %OwnerSession{} = owner} = claim, connection) do
    binding = %{
      "owner_id" => owner.owner_id,
      "session_id" => owner.session_id,
      "connection_id" => claim.connection_id,
      "version" => claim.version,
      "tenant_id" => connection.tenant_id,
      "organization_id" => connection.organization_id
    }

    worker = Oban.Worker.to_string(AgenticAssistantPlatformVe.Workers.ProviderRefreshWorker)

    from(j in Oban.Job,
      where: j.id == ^claim.job_id and j.worker == ^worker,
      where: j.state in ["available", "scheduled", "retryable", "executing"],
      where: fragment("? @> ?", j.args, type(^binding, :map))
    )
  end

  @doc "Resolves an enabled, proven connection for server-derived runtime scope."
  def resolve(scope, provider) when provider in [:openai, :openrouter] do
    with {:ok, attrs} <- scope_attrs(scope),
         true <- active_scope?(scope),
         %ProviderConnection{} = connection <-
           Repo.one(from(c in scope_query(attrs), where: c.provider == ^to_string(provider)),
             log: false
           ),
         true <- connection.status != "disabled" do
      valid_expiry =
        connection.auth_mode != "oauth" or
          (connection.expires_at && DateTime.compare(connection.expires_at, now()) == :gt)

      if connection.status == "ready" && connection.encrypted_credentials && valid_expiry &&
           is_nil(connection.refresh_lease),
         do: {:ok, connection},
         else: {:error, :provider_unverified}
    else
      _other -> {:error, :provider_unavailable}
    end
  end

  @doc "Resolves only the current proven exact profile, independently of other profile selections."
  def resolve(scope, provider, profile) when profile in ["storefront", "admin"] do
    with {:ok, connection} <- resolve(scope, provider),
         true <-
           AgenticAssistantPlatformVe.AgentRuntime.Inference.ProfileProof.valid?(
             connection,
             profile
           ) do
      {:ok, connection}
    else
      false -> {:error, :provider_unverified}
      error -> error
    end
  end

  def resolve(_, _, _), do: {:error, :provider_unverified}

  defp owner_transaction(%OwnerSession{} = ref, scope, fun) do
    Repo.transaction(
      fn ->
        authorize!(ref)
        fun.(active_scope!(scope))
      end,
      log: false
    )
  end

  defp owner_transaction(_, _, _), do: {:error, :unauthorized}

  @doc false
  def authorize_owner!(ref), do: authorize!(ref)

  defp authorize!(%OwnerSession{owner_id: owner_id, session_id: session_id, digest: digest} = ref)
       when is_integer(owner_id) and is_integer(session_id) and is_binary(digest) and
              byte_size(digest) == 32 do
    query =
      from s in UserToken,
        join: u in User,
        on: u.id == s.accounts_user_id,
        where:
          s.id == ^ref.session_id and s.token == ^ref.digest and
            s.accounts_user_id == ^ref.owner_id,
        where:
          s.context == "session" and s.expires_at > ^now() and u.status == "active" and
            u.role == "owner",
        select: s.id,
        lock: "FOR SHARE"

    unless Repo.one(query, log: false), do: Repo.rollback(:unauthorized)
    :ok
  end

  defp authorize!(_), do: Repo.rollback(:unauthorized)

  defp active_scope!(scope) do
    with {:ok, attrs} <- scope_attrs(scope), true <- lock_active_scope?(scope) do
      attrs
    else
      _other -> Repo.rollback(:scope_unavailable)
    end
  end

  defp lock_active_scope?({:tenant, id}),
    do:
      not is_nil(
        Repo.one(
          from(t in Tenant,
            where: t.id == ^id and t.status == "active",
            select: t.id,
            lock: "FOR SHARE"
          ),
          log: false
        )
      )

  defp lock_active_scope?({:organization, id}),
    do:
      not is_nil(
        Repo.one(
          from(o in Organization,
            where: o.id == ^id and o.status == "active",
            select: o.id,
            lock: "FOR SHARE"
          ),
          log: false
        )
      )

  defp active_scope?({:tenant, id}),
    do: Repo.exists?(from(t in Tenant, where: t.id == ^id and t.status == "active"), log: false)

  defp active_scope?({:organization, id}),
    do:
      Repo.exists?(from(o in Organization, where: o.id == ^id and o.status == "active"),
        log: false
      )

  defp active_scope?(_), do: false

  defp scope_attrs({:tenant, id}) when is_integer(id) and id > 0,
    do: {:ok, %{tenant_id: id, organization_id: nil}}

  defp scope_attrs({:organization, id}) when is_integer(id) and id > 0,
    do: {:ok, %{tenant_id: nil, organization_id: id}}

  defp scope_attrs(_), do: {:error, :scope_unavailable}

  defp scope_query(%{tenant_id: id}) when is_integer(id),
    do: from(c in ProviderConnection, where: c.tenant_id == ^id and is_nil(c.organization_id))

  defp scope_query(%{organization_id: id}) when is_integer(id),
    do: from(c in ProviderConnection, where: c.organization_id == ^id and is_nil(c.tenant_id))

  defp fetch_locked(attrs, provider),
    do:
      Repo.one(from(c in scope_query(attrs), where: c.provider == ^provider, lock: "FOR UPDATE"),
        log: false
      )

  defp persist!(connection, attrs) do
    changeset =
      connection
      |> Ecto.Changeset.change(attrs)
      |> Ecto.Changeset.unique_constraint([:tenant_id, :provider])
      |> Ecto.Changeset.unique_constraint([:organization_id, :provider])
      |> Ecto.Changeset.unique_constraint(:subject_digest)

    case Repo.insert_or_update(changeset, log: false) do
      {:ok, connection} -> connection
      {:error, _changeset} -> Repo.rollback(:provider_connection_conflict)
    end
  end

  defp public(connection) do
    connection
    |> Map.take([
      :id,
      :tenant_id,
      :organization_id,
      :provider,
      :auth_mode,
      :auth_version,
      :status,
      :selections,
      :proofs,
      :expires_at,
      :updated_at
    ])
    |> Map.put(:catalog, %{"models" => ModelCatalog.visible(connection.catalog["models"] || [])})
  end

  defp hash(value), do: :crypto.hash(:sha256, value)
  defp now, do: DateTime.utc_now(:second)
  defp safe_key?(key), do: String.valid?(key) and not Regex.match?(~r/[\x00-\x20\x7F]/u, key)

  if @allow_test_credentials do
    defp require_private_key!, do: :ok
  else
    defp require_private_key! do
      unless AgenticAssistantPlatformVe.Vault.private_key?(),
        do: Repo.rollback(:private_credentials_key_required)
    end
  end

  defp host_id! do
    Repo.insert_all(
      "agent_provider_installations",
      [%{id: 1, host_uuid: Ecto.UUID.bingenerate()}],
      on_conflict: :nothing,
      log: false
    )

    uuid =
      Repo.one(
        from(i in "agent_provider_installations",
          where: i.id == 1,
          select: type(i.host_uuid, Ecto.UUID)
        ),
        log: false
      )

    "urn:uuid:" <> uuid
  end

  defp decode_authorization!(encrypted) do
    payload = Jason.decode!(encrypted)
    {:ok, expires_at, _} = DateTime.from_iso8601(payload["expires_at"])

    struct!(OpenAIOAuth.Authorization,
      state: payload["state"],
      nonce: payload["nonce"],
      verifier: payload["verifier"],
      client_id: payload["client_id"],
      redirect_uri: payload["redirect_uri"],
      expires_at: expires_at
    )
  end
end
