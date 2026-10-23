defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Renewal do
  @moduledoc "Renewal needs a new native Rails bootstrap; old local expiry never grants authority."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run, Scope}

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Approval,
    Authorization,
    Client,
    Delegation,
    Integrations,
    OAuthAttempt,
    Sessions,
    StaffSession
  }

  def renew(%Sessions.Ref{} = ref, assertion, nonce, origin, opts) do
    with %StaffSession{} = session <- renewal_session(ref),
         {:ok, integration} <- Integrations.get(session.integration_id),
         true <- origin == integration.issuer and session.store_id == integration.store_id,
         {:ok, claims} <- Delegation.verify(integration, assertion, nonce),
         true <- claims["sub"] == session.actor_id,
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
             session.actor_id,
             claims["delegation_id"],
             projection
           ) do
      reusable = reusable_grant(session, integration, claims["delegation_id"], opts)
      commit(ref, integration, claims, projection, expiry, reusable)
    else
      _ -> {:error, :admin_authorization_required}
    end
  end

  def renew(_, _, _, _, _), do: {:error, :admin_authorization_required}

  defp renewal_session(%Sessions.Ref{id: id, digest: digest}) do
    Repo.one(
      from(s in StaffSession,
        where:
          s.id == ^id and s.token_digest == ^digest and
            s.status in ["pending", "ready"]
      ),
      log: false
    )
  end

  defp reusable_grant(session, integration, delegation, opts) do
    with true <- session.integration_version == integration.version and session.status == "ready",
         %DateTime{} <- session.grant_expires_at,
         true <- DateTime.compare(session.grant_expires_at, DateTime.utc_now()) == :gt,
         {:ok, %{"access_token" => bearer}} <- Jason.decode(session.encrypted_grant || "{}"),
         {:ok, projection} <-
           Client.request(integration, :authorization, delegation, %{}, bearer, opts),
         {:ok, expiry} <-
           Authorization.projection(integration, session.actor_id, delegation, projection) do
      {:ok, session.encrypted_grant, Admission.min_time(session.grant_expires_at, expiry),
       projection}
    else
      _ -> :consent_required
    end
  end

  defp commit(ref, integration, claims, projection, expiry, reusable) do
    token = Sessions.new_token()
    state = random()
    verifier = random()

    Admission.transaction(fn now ->
      Scope.lock!({:tenant, integration.tenant_id})

      session =
        Repo.one(
          from(s in StaffSession,
            where:
              s.id == ^ref.id and s.token_digest == ^ref.digest and
                s.status in ["pending", "ready"],
            lock: "FOR UPDATE"
          ),
          log: false
        ) || Repo.rollback(:admin_authorization_required)

      current =
        Repo.one(
          from(i in AgenticAssistantPlatformVe.AgentRuntime.Admin.Integration,
            where:
              i.id == ^integration.id and i.status == "active" and
                i.version == ^integration.version,
            lock: "FOR SHARE"
          ),
          log: false
        ) || Repo.rollback(:admin_authorization_required)

      unless current.tenant_id == session.tenant_id and current.store_id == session.store_id and
               session.actor_id == claims["sub"],
             do: Repo.rollback(:admin_authorization_required)

      roots =
        Repo.all(
          from(r in Run,
            where:
              r.admin_session_id == ^session.id and is_nil(r.parent_id) and
                r.status in ["queued", "running", "awaiting_approval", "blocked_unknown"]
          ),
          log: false
        )

      Enum.each(roots, &AgenticAssistantPlatformVe.AgentRuntime.cancel_tree!(&1, "cancelled"))

      Repo.update_all(
        from(a in Approval,
          where: a.session_id == ^session.id and a.status in ["pending", "approving", "approved"]
        ),
        [set: [status: "expired", encrypted_native_nonce: nil]],
        log: false
      )

      Repo.update_all(
        from(a in OAuthAttempt,
          where: a.session_id == ^session.id and a.status in ["pending", "exchanging"]
        ),
        [set: [status: "rejected", encrypted_verifier: nil]],
        log: false
      )

      {status, grant, grant_expiry, projection} =
        case reusable do
          {:ok, grant, granted_until, authorized} -> {"ready", grant, granted_until, authorized}
          :consent_required -> {"pending", nil, nil, projection}
        end

      expiry = Admission.min_time(expiry, DateTime.add(now, 900))
      expiry = if grant_expiry, do: Admission.min_time(expiry, grant_expiry), else: expiry

      session =
        session
        |> Ecto.Changeset.change(
          delegation_id: claims["delegation_id"],
          integration_version: current.version,
          bootstrap_digest: :crypto.hash(:sha256, integration.id <> ":" <> claims["jti"]),
          token_digest: :crypto.hash(:sha256, token),
          expires_at: expiry,
          status: status,
          encrypted_grant: grant,
          grant_expires_at: grant_expiry,
          permissions: projection["permissions"],
          authority_digest: projection["authority_digest"],
          trace_access: projection["read_agent_runtime_traces"]
        )
        |> Ecto.Changeset.unique_constraint(:bootstrap_digest)
        |> Ecto.Changeset.unique_constraint([:integration_id, :delegation_id])
        |> Repo.update(log: false)
        |> case do
          {:ok, s} -> s
          {:error, _} -> Repo.rollback(:admin_authorization_required)
        end

      url =
        if status == "pending" do
          Repo.insert!(
            %OAuthAttempt{
              session_id: session.id,
              state_digest: :crypto.hash(:sha256, state),
              encrypted_verifier: verifier,
              expires_at: Admission.min_time(expiry, DateTime.add(now, 300))
            },
            log: false
          )

          Sessions.authorization_url(integration, state, verifier, projection["permissions"])
        end

      %{
        session_id: session.id,
        session_token: token,
        expires_at: expiry,
        connected: status == "ready",
        authorize_url: url
      }
    end)
  end

  defp random, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
end
