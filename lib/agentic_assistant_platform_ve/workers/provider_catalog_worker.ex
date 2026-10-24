defmodule AgenticAssistantPlatformVe.Workers.ProviderCatalogWorker do
  @moduledoc "Bounded owner-requested model discovery without credentials in job arguments."
  use Oban.Worker, queue: :llm_validation, max_attempts: 1
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Accounts.UserToken}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    ConnectionProfiles,
    OAuthHTTP
  }

  def enqueue(%Connections.OwnerSession{} = ref, connection) do
    %{
      owner_id: ref.owner_id,
      session_id: ref.session_id,
      connection_id: connection.id,
      tenant_id: connection.tenant_id,
      organization_id: connection.organization_id,
      version: connection.auth_version
    }
    |> new()
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{} = job), do: perform(job, OAuthHTTP)

  @doc false
  def perform(%Oban.Job{args: args}, client) do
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
         {:ok, _} <-
           ConnectionProfiles.discover(ref, scope, args["connection_id"], client,
             expected_version: args["version"]
           ) do
      :ok
    else
      _ -> {:cancel, :provider_discovery_unavailable}
    end
  end
end
