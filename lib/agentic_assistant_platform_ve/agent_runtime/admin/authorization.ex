defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Authorization do
  @moduledoc "Current native staff/role/grant intersection; cached browser flags grant nothing."
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Client, Sessions, StaffSession}

  defmodule Authority do
    @moduledoc false
    @derive {Inspect, only: [:session_id, :tenant_id]}
    defstruct [
      :session_id,
      :tenant_id,
      :actor_id,
      :store_id,
      :delegation_id,
      :integration,
      :bearer,
      :permissions,
      :digest,
      :trace_access,
      :expires_at
    ]
  end

  def check(ref, opts \\ []) do
    with {:ok, session, integration} <- Sessions.snapshot(ref),
         {:ok, %{"access_token" => bearer}} <- Jason.decode(session.encrypted_grant),
         true <- DateTime.compare(session.grant_expires_at, DateTime.utc_now()) == :gt,
         {:ok, result} <-
           Client.request(integration, :authorization, session.delegation_id, %{}, bearer, opts),
         {:ok, expiry} <- projection(integration, session.actor_id, session.delegation_id, result),
         {:ok, _current, current_integration} <- Sessions.snapshot(ref),
         true <- current_integration.version == integration.version do
      {:ok,
       %Authority{
         session_id: session.id,
         tenant_id: session.tenant_id,
         actor_id: session.actor_id,
         store_id: session.store_id,
         delegation_id: session.delegation_id,
         integration: integration,
         bearer: bearer,
         permissions: result["permissions"],
         digest: result["authority_digest"],
         trace_access: result["read_agent_runtime_traces"],
         expires_at: expiry
       }}
    else
      _ -> {:error, :admin_authorization_required}
    end
  rescue
    _ -> {:error, :admin_authorization_required}
  end

  @doc false
  def for_run(run, opts \\ []) do
    with %StaffSession{} = session <- Repo.get(StaffSession, run.admin_session_id, log: false),
         true <- session.tenant_id == run.tenant_id do
      check(%Sessions.Ref{id: session.id, digest: session.token_digest}, opts)
    else
      _ -> {:error, :admin_authorization_required}
    end
  end

  @doc false
  def projection(integration, actor, delegation_id, p) when is_map(p) do
    with true <-
           p["delegation_id"] == delegation_id and p["tenant_public_id"] == integration.binding_id and
             p["actor_id"] == actor and p["store_id"] == integration.store_id,
         {:ok, expiry} <- timestamp(p["expires_at"]),
         true <-
           DateTime.compare(expiry, DateTime.utc_now()) == :gt and
             DateTime.diff(expiry, DateTime.utc_now()) <= 900,
         permissions when is_list(permissions) and length(permissions) in 1..200 <-
           p["permissions"],
         true <-
           Enum.all?(
             permissions,
             &(is_binary(&1) and byte_size(&1) <= 100 and
                 Regex.match?(~r/\A(?:read|write)_[a-z_]+\z/, &1) and
                 not String.ends_with?(&1, "_all"))
           ),
         true <- is_boolean(p["read_agent_runtime_traces"]),
         digest when is_binary(digest) <- p["authority_digest"],
         true <- Regex.match?(~r/\A[0-9a-f]{64}\z/, digest) do
      {:ok, expiry}
    else
      _ -> {:error, :invalid_admin_authority}
    end
  rescue
    _ -> {:error, :invalid_admin_authority}
  end

  def projection(_, _, _, _), do: {:error, :invalid_admin_authority}

  @doc false
  def timestamp(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, time, _} ->
        {:ok, DateTime.from_unix!(DateTime.to_unix(time, :microsecond), :microsecond)}

      _ ->
        {:error, :invalid_timestamp}
    end
  end

  def timestamp(_), do: {:error, :invalid_timestamp}

  def permits?(%Authority{permissions: permissions}, required),
    do: Enum.all?(required, &(&1 in permissions))
end
