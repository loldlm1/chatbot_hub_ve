defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Sessions do
  @moduledoc "Short-lived staff capabilities; PKCE and native grants remain server-side."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Authorization,
    Client,
    Conversation,
    Delegation,
    Integration,
    Integrations,
    OAuthAttempt,
    StaffSession
  }

  defmodule Ref do
    @moduledoc false
    @derive {Inspect, only: [:id]}
    defstruct [:id, :digest]
  end

  def bootstrap(integration_id, assertion, nonce, parent_origin, opts \\ []) do
    with {:ok, integration} <- Integrations.get(integration_id),
         true <- integration.issuer == parent_origin,
         {:ok, claims} <- Delegation.verify(integration, assertion, nonce),
         {:ok, projection} <-
           Client.request(
             integration,
             :redeem,
             nil,
             %{assertion: assertion, nonce: nonce},
             nil,
             opts
           ),
         {:ok, expiry} <-
           Authorization.projection(
             integration,
             claims["sub"],
             claims["delegation_id"],
             projection
           ) do
      create_session(integration, claims, expiry, projection)
    else
      _ -> {:error, :invalid_bootstrap}
    end
  end

  def renew(ref, assertion, nonce, parent_origin, opts \\ []),
    do:
      AgenticAssistantPlatformVe.AgentRuntime.Admin.Renewal.renew(
        ref,
        assertion,
        nonce,
        parent_origin,
        opts
      )

  defp create_session(integration, claims, expiry, projection) do
    token = new_token()
    state = random()
    verifier = random()

    result =
      Repo.transaction(
        fn ->
          current = Repo.get!(Integration, integration.id, log: false)

          unless current.version == integration.version and current.status == "active",
            do: Repo.rollback(:invalid_bootstrap)

          AgenticAssistantPlatformVe.AgentRuntime.Scope.lock!({:tenant, integration.tenant_id})

          session = %StaffSession{
            tenant_id: integration.tenant_id,
            integration_id: integration.id,
            integration_version: integration.version,
            actor_id: claims["sub"],
            store_id: integration.store_id,
            delegation_id: claims["delegation_id"],
            token_digest: hash(token),
            bootstrap_digest: hash(integration.id <> ":" <> claims["jti"]),
            expires_at: min_time(expiry, DateTime.add(now(), 900)),
            permissions: projection["permissions"],
            authority_digest: projection["authority_digest"]
          }

          changeset =
            session
            |> Ecto.Changeset.change()
            |> Ecto.Changeset.unique_constraint(:bootstrap_digest)
            |> Ecto.Changeset.unique_constraint([:integration_id, :delegation_id])

          session =
            case Repo.insert(changeset, log: false) do
              {:ok, session} -> session
              {:error, _} -> Repo.rollback(:invalid_bootstrap)
            end

          Repo.insert!(
            %OAuthAttempt{
              session_id: session.id,
              state_digest: hash(state),
              encrypted_verifier: verifier,
              expires_at: min_time(session.expires_at, DateTime.add(now(), 300))
            },
            log: false
          )

          %{
            session_token: token,
            session_id: session.id,
            expires_at: session.expires_at,
            authorize_url:
              authorization_url(integration, state, verifier, projection["permissions"])
          }
        end,
        log: false
      )

    result
  end

  def authenticate(token) when is_binary(token) and byte_size(token) in 32..128 do
    case Repo.one(
           from(s in StaffSession,
             where:
               s.token_digest == ^hash(token) and
                 s.status in ["pending", "ready"] and s.expires_at > ^now()
           ),
           log: false
         ) do
      %StaffSession{id: id, token_digest: digest} -> {:ok, %Ref{id: id, digest: digest}}
      _ -> {:error, :admin_authorization_required}
    end
  end

  def authenticate(_), do: {:error, :admin_authorization_required}

  def snapshot(ref, statuses \\ ["ready"])

  def snapshot(%Ref{id: id, digest: digest}, statuses)
      when is_binary(id) and is_binary(digest) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %StaffSession{} = session <-
           Repo.one(
             from(s in StaffSession,
               where:
                 s.id == ^id and s.token_digest == ^digest and s.status in ^statuses and
                   s.expires_at > ^now()
             ),
             log: false
           ),
         {:ok, integration} <- Integrations.get(session.integration_id),
         true <- integration.version == session.integration_version do
      {:ok, session, integration}
    else
      _ -> {:error, :admin_authorization_required}
    end
  end

  def snapshot(_, _), do: {:error, :admin_authorization_required}

  def revoke(%Ref{} = ref) do
    result =
      AgenticAssistantPlatformVe.AgentRuntime.Admission.transaction(fn _ ->
        {session, _} = locked_snapshot!(ref, ["pending", "ready"])

        Repo.all(
          from(r in AgenticAssistantPlatformVe.AgentRuntime.Run,
            where:
              r.admin_session_id == ^session.id and is_nil(r.parent_id) and
                r.status in ["queued", "running", "awaiting_approval", "blocked_unknown"]
          ),
          log: false
        )
        |> Enum.each(&AgenticAssistantPlatformVe.AgentRuntime.cancel_tree!(&1, "cancelled"))

        Repo.update_all(
          from(a in OAuthAttempt,
            where: a.session_id == ^session.id and a.status in ["pending", "exchanging"]
          ),
          [set: [status: "rejected", encrypted_verifier: nil]],
          log: false
        )

        session
        |> Ecto.Changeset.change(status: "revoked", encrypted_grant: nil)
        |> Repo.update!(log: false)
      end)

    case result do
      {:ok, _} -> :ok
      _ -> {:error, :admin_authorization_required}
    end
  end

  def renewal_ref(token) when is_binary(token) and byte_size(token) in 32..128 do
    case Repo.one(
           from(s in StaffSession,
             where: s.token_digest == ^hash(token) and s.status in ["pending", "ready"]
           ),
           log: false
         ) do
      %StaffSession{} = session ->
        with {:ok, integration} <- Integrations.get(session.integration_id),
             do: {:ok, %Ref{id: session.id, digest: session.token_digest}, integration}

      _ ->
        {:error, :admin_authorization_required}
    end
  end

  def renewal_ref(_), do: {:error, :admin_authorization_required}

  def callback_integration(state) when is_binary(state) and byte_size(state) in 32..128 do
    with %OAuthAttempt{} = attempt <-
           Repo.one(
             from(a in OAuthAttempt,
               where:
                 a.state_digest == ^hash(state) and a.status == "pending" and
                   a.expires_at > ^now()
             ),
             log: false
           ),
         %StaffSession{} = session <- Repo.get(StaffSession, attempt.session_id, log: false),
         {:ok, _, integration} <-
           snapshot(%Ref{id: session.id, digest: session.token_digest}, ["pending"]) do
      {:ok, integration}
    else
      _ -> {:error, :admin_authorization_required}
    end
  end

  def callback_integration(_), do: {:error, :admin_authorization_required}

  def complete_oauth(params, opts \\ []) do
    with {:ok, claim} <- claim_callback(params),
         {:ok, grant} <-
           Client.request(
             claim.integration,
             :token,
             nil,
             [
               grant_type: "authorization_code",
               code: claim.code,
               code_verifier: claim.verifier,
               client_id: claim.integration.client_id,
               redirect_uri: callback(claim.integration),
               resource: claim.integration.issuer <> "/api/v3/admin"
             ],
             nil,
             opts
           ),
         {:ok, credentials, expiry} <- normalize_grant(grant),
         {:ok, projection} <-
           Client.request(
             claim.integration,
             :authorization,
             claim.session.delegation_id,
             %{},
             credentials["access_token"],
             opts
           ),
         {:ok, native_expiry} <-
           Authorization.projection(
             claim.integration,
             claim.session.actor_id,
             claim.session.delegation_id,
             projection
           ) do
      finish_callback(claim, credentials, min_time(expiry, native_expiry), projection)
    else
      _ -> {:error, :admin_authorization_required}
    end
  end

  defp claim_callback(%{"state" => state, "code" => code})
       when is_binary(state) and byte_size(state) <= 128 and is_binary(code) and
              byte_size(code) in 1..4096 do
    Repo.transaction(
      fn ->
        attempt =
          Repo.one(
            from(a in OAuthAttempt,
              where:
                a.state_digest == ^hash(state) and
                  a.status == "pending" and a.expires_at > ^now(),
              lock: "FOR UPDATE"
            ),
            log: false
          )

        unless attempt, do: Repo.rollback(:admin_authorization_required)
        session = Repo.get!(StaffSession, attempt.session_id, log: false)
        ref = %Ref{id: session.id, digest: session.token_digest}

        {session, integration} =
          case snapshot(ref, ["pending"]) do
            {:ok, s, i} -> {s, i}
            _ -> Repo.rollback(:admin_authorization_required)
          end

        attempt
        |> Ecto.Changeset.change(status: "exchanging", encrypted_verifier: nil)
        |> Repo.update!(log: false)

        %{
          attempt_id: attempt.id,
          session: session,
          integration: integration,
          code: code,
          verifier: attempt.encrypted_verifier
        }
      end,
      log: false
    )
  end

  defp claim_callback(_), do: {:error, :admin_authorization_required}

  defp finish_callback(claim, grant, expiry, projection) do
    Repo.transaction(
      fn ->
        ref = %Ref{id: claim.session.id, digest: claim.session.token_digest}
        {session, integration} = locked_snapshot!(ref, ["pending"])

        attempt =
          Repo.one!(from(a in OAuthAttempt, where: a.id == ^claim.attempt_id, lock: "FOR UPDATE"),
            log: false
          )

        unless attempt.status == "exchanging" and
                 DateTime.compare(attempt.expires_at, now()) == :gt,
               do: Repo.rollback(:admin_authorization_required)

        unless integration.version == claim.integration.version,
          do: Repo.rollback(:admin_authorization_required)

        session
        |> Ecto.Changeset.change(
          status: "ready",
          encrypted_grant: Jason.encode!(grant),
          grant_expires_at: expiry,
          expires_at: min_time(session.expires_at, expiry),
          permissions: projection["permissions"],
          authority_digest: projection["authority_digest"],
          trace_access: projection["read_agent_runtime_traces"]
        )
        |> Repo.update!(log: false)

        attempt |> Ecto.Changeset.change(status: "completed") |> Repo.update!(log: false)
        %{connected: true}
      end,
      log: false
    )
  end

  def new_conversation(%Ref{} = ref, opts \\ []) do
    with {:ok, authority} <- Authorization.check(ref, opts) do
      Repo.transaction(
        fn ->
          local!(authority.session_id, authority.tenant_id, now())

          Repo.insert!(
            %Conversation{tenant_id: authority.tenant_id, session_id: authority.session_id},
            log: false
          )
          |> Map.take([:id])
        end,
        log: false
      )
    end
  end

  @doc false
  def local!(id, tenant_id, timestamp) do
    session =
      Repo.one(
        from(s in StaffSession,
          where:
            s.id == ^id and s.tenant_id == ^tenant_id and
              s.status == "ready" and s.expires_at > ^timestamp and
              s.grant_expires_at > ^timestamp,
          lock: "FOR SHARE"
        ),
        log: false
      ) || Repo.rollback(:admin_authorization_required)

    integration =
      Repo.one(
        from(i in Integration,
          where:
            i.id == ^session.integration_id and
              i.tenant_id == ^tenant_id and i.status == "active" and
              i.version == ^session.integration_version,
          lock: "FOR SHARE"
        ),
        log: false
      ) || Repo.rollback(:admin_authorization_required)

    unless integration.store_id == session.store_id and session.encrypted_grant,
      do: Repo.rollback(:admin_authorization_required)

    session
  end

  @doc false
  def locked_snapshot!(%Ref{id: id, digest: digest}, statuses) do
    scope_session =
      Repo.get(StaffSession, id, log: false) || Repo.rollback(:admin_authorization_required)

    AgenticAssistantPlatformVe.AgentRuntime.Scope.lock!({:tenant, scope_session.tenant_id})

    session =
      Repo.one(
        from(s in StaffSession,
          where:
            s.id == ^id and s.token_digest == ^digest and
              s.status in ^statuses and s.expires_at > ^now(),
          lock: "FOR UPDATE"
        ),
        log: false
      ) || Repo.rollback(:admin_authorization_required)

    integration =
      Repo.one(
        from(i in Integration,
          where:
            i.id == ^session.integration_id and
              i.version == ^session.integration_version and i.status == "active",
          lock: "FOR SHARE"
        ),
        log: false
      ) || Repo.rollback(:admin_authorization_required)

    {session, integration}
  end

  defp normalize_grant(%{"access_token" => token, "expires_in" => seconds} = grant)
       when is_binary(token) and byte_size(token) in 16..2048 and is_integer(seconds) and
              seconds in 1..86_400 do
    if is_binary(grant["token_type"]) and String.downcase(grant["token_type"]) == "bearer" and
         not Regex.match?(~r/[\x00-\x20\x7F]/, token),
       do: {:ok, %{"access_token" => token}, DateTime.add(now(), seconds)},
       else: {:error, :invalid_grant}
  end

  defp normalize_grant(_), do: {:error, :invalid_grant}
  @doc false
  def authorization_url(integration, state, verifier, permissions) do
    integration.issuer <>
      "/oauth/authorize?" <>
      URI.encode_query(%{
        "client_id" => integration.client_id,
        "response_type" => "code",
        "state" => state,
        "redirect_uri" => callback(integration),
        "resource" => integration.issuer <> "/api/v3/admin",
        "scope" => Enum.join(permissions, " "),
        "code_challenge_method" => "S256",
        "code_challenge" => Base.url_encode64(hash(verifier), padding: false)
      })
  end

  defp callback(integration), do: integration.audience <> "/admin-assistant/oauth/callback"
  defp hash(value), do: :crypto.hash(:sha256, value)
  @doc false
  def new_token, do: "aapv_ast_" <> random()
  defp random, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  defp now, do: DateTime.utc_now()
  defp min_time(a, b), do: AgenticAssistantPlatformVe.AgentRuntime.Admission.min_time(a, b)
end
