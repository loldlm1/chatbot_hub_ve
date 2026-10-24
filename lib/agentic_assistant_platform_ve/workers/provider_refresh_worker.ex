defmodule AgenticAssistantPlatformVe.Workers.ProviderRefreshWorker do
  @moduledoc "One-shot owner-requested OAuth renewal; credentials never enter job arguments."
  use Oban.Worker, queue: :llm_validation, max_attempts: 1
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Accounts.UserToken}
  alias AgenticAssistantPlatformVe.AgentRuntime.Scope

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    Registration,
    OAuthHTTP,
    ProviderConnection
  }

  def enqueue(%Connections.OwnerSession{} = ref, scope, id, version) do
    Repo.transaction(
      fn ->
        Connections.authorize_owner!(ref)
        Scope.lock!(scope)

        c =
          Repo.one(
            from(c in Scope.owned_query(ProviderConnection, scope),
              where: c.id == ^id,
              lock: "FOR UPDATE"
            ),
            log: false
          )

        Connections.authorize_owner!(ref)

        unless c && c.auth_version == version && c.status in ["ready", "pending_proof"],
          do: Repo.rollback(:stale_provider_registration)

        unless c.provider == "openai" and c.auth_mode == "oauth" and c.encrypted_credentials,
          do: Repo.rollback(:provider_refresh_unavailable)

        if c.refresh_lease && c.refresh_until &&
             DateTime.compare(c.refresh_until, DateTime.utc_now()) == :gt,
           do: Repo.rollback(:refresh_in_progress)

        %{
          owner_id: ref.owner_id,
          session_id: ref.session_id,
          connection_id: c.id,
          tenant_id: c.tenant_id,
          organization_id: c.organization_id,
          version: c.auth_version
        }
        |> new()
        |> Oban.insert!()
      end,
      log: false
    )
  end

  def enqueue(_, _, _, _), do: {:error, :unauthorized}

  @impl Oban.Worker
  def perform(%Oban.Job{} = job), do: perform(job, OAuthHTTP)

  @doc false
  def perform(%Oban.Job{args: args} = job, client) do
    scope =
      if args["tenant_id"],
        do: {:tenant, args["tenant_id"]},
        else: {:organization, args["organization_id"]}

    session =
      Repo.one(
        from(s in UserToken,
          where:
            s.id == ^args["session_id"] and s.accounts_user_id == ^args["owner_id"] and
              s.context == "session"
        ),
        log: false
      )

    with %UserToken{} <- session,
         ref = %Connections.OwnerSession{
           owner_id: args["owner_id"],
           session_id: session.id,
           digest: session.token
         },
         {:ok, _connection} <-
           Registration.refresh(ref, scope, args["connection_id"], args["version"], client,
             job_id: job.id
           ) do
      :ok
    else
      _ -> {:cancel, :provider_refresh_unavailable}
    end
  end
end
