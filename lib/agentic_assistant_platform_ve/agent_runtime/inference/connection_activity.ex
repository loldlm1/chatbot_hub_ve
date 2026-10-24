defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionActivity do
  @moduledoc "Current owner-scoped status only; polling performs no provider or scheduling work."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Run, Scope}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    OAuthAttempt,
    ProfileProof,
    ProofRuns,
    ProviderConnection
  }

  alias AgenticAssistantPlatformVe.Workers.{ProviderCatalogWorker, ProviderRefreshWorker}

  @doc "Projects current account choices and exactly bound asynchronous activity."
  def snapshot(%Connections.OwnerSession{} = ref, scope) do
    Repo.transaction(
      fn ->
        Connections.authorize_owner!(ref)
        Scope.lock!(scope)

        connections =
          Repo.all(
            from(c in Scope.owned_query(ProviderConnection, scope),
              order_by: c.id,
              lock: "FOR SHARE"
            ),
            log: false
          )

        {:ok, public} = Connections.list(ref, scope)
        now = DateTime.utc_now()

        rows =
          Enum.map(connections, fn c ->
            discovery = discovery(ref, c)
            proofs = Map.new(["storefront", "admin"], &{&1, proof(ref, c, &1, now)})

            activity = %{
              discovery: discovery,
              refresh: refresh(ref, c),
              proofs: proofs,
              availability: availability(c, now)
            }

            public |> Enum.find(&(&1.id == c.id)) |> Map.put(:activity, activity)
          end)

        oauth = oauth(ref, scope, connections, now)

        pending =
          oauth == :pending or
            Enum.any?(rows, fn r ->
              r.activity.discovery in [:queued, :running] or
                r.activity.refresh in [:queued, :running] or
                r.activity.availability == :refreshing or
                Enum.any?(r.activity.proofs, fn {_, v} -> v in [:queued, :running] end)
            end)

        %{connections: rows, oauth: oauth, pending?: pending}
      end,
      log: false
    )
  end

  def snapshot(_, _), do: {:error, :unauthorized}

  defp discovery(ref, c) do
    binding = %{
      "owner_id" => ref.owner_id,
      "session_id" => ref.session_id,
      "connection_id" => c.id,
      "version" => c.auth_version,
      "tenant_id" => c.tenant_id,
      "organization_id" => c.organization_id
    }

    worker = Oban.Worker.to_string(ProviderCatalogWorker)

    state =
      Repo.one(
        from(j in Oban.Job,
          where: j.worker == ^worker and fragment("? @> ?", j.args, type(^binding, :map)),
          order_by: [desc: j.id],
          limit: 1,
          select: j.state
        ),
        log: false
      )

    job_status(state)
  end

  defp refresh(ref, c) do
    binding = %{
      "owner_id" => ref.owner_id,
      "session_id" => ref.session_id,
      "connection_id" => c.id,
      "tenant_id" => c.tenant_id,
      "organization_id" => c.organization_id
    }

    version = Integer.to_string(c.auth_version)
    worker = Oban.Worker.to_string(ProviderRefreshWorker)

    state =
      Repo.one(
        from(j in Oban.Job,
          where: j.worker == ^worker and fragment("? @> ?", j.args, type(^binding, :map)),
          where:
            fragment("?->>'version'", j.args) == ^version or
              fragment("?->>'completed_version'", j.meta) == ^version,
          order_by: [desc: j.id],
          limit: 1,
          select: j.state
        ),
        log: false
      )

    job_status(state)
  end

  defp job_status(state) do
    case state do
      s when s in ["available", "scheduled", "retryable"] -> :queued
      "executing" -> :running
      "completed" -> :completed
      s when s in ["cancelled", "discarded"] -> :unavailable
      _ -> :idle
    end
  end

  defp proof(ref, c, profile, now) do
    cond do
      not is_map(c.selections[profile]) ->
        :unselected

      true ->
        digest = ProfileProof.digest(c.selections[profile])

        state =
          Repo.one(
            from(r in Scope.owned_query(Run, Scope.of(c)),
              join: b in ProofRuns.Binding,
              on: b.run_id == r.id,
              where:
                r.purpose == "proof" and r.profile == ^profile and is_nil(r.parent_id) and
                  r.root_id == r.id,
              where:
                b.connection_id == ^c.id and b.auth_version == ^c.auth_version and
                  b.selection_digest == ^digest,
              where:
                b.owner_id == ^ref.owner_id and b.session_id == ^ref.session_id and
                  b.expires_at > ^now,
              order_by: [desc: r.inserted_at, desc: r.id],
              limit: 1,
              select: r.status
            ),
            log: false
          )

        case state do
          "queued" ->
            :queued

          "running" ->
            :running

          s when s in [nil, "completed"] ->
            cond do
              ProfileProof.valid?(c, profile) -> :verified
              is_nil(s) -> :unverified
              true -> :unavailable
            end

          _ ->
            :unavailable
        end
    end
  end

  defp oauth(ref, scope, connections, now) do
    attempt =
      Repo.one(
        from(a in Scope.owned_query(OAuthAttempt, scope),
          where: a.owner_id == ^ref.owner_id and a.session_id == ^ref.session_id,
          order_by: [desc: a.id],
          limit: 1,
          select: %{
            status: a.status,
            expires_at: a.expires_at,
            connection_id: a.connection_id,
            connection_version: a.connection_version
          }
        ),
        log: false
      )

    case attempt do
      %{status: "completed"} ->
        :completed

      %{status: status, expires_at: expiry} = attempt when status in ["pending", "exchanging"] ->
        current = Enum.find(connections, &(&1.provider == "openai"))

        cond do
          not current_attempt?(attempt, current) -> :unavailable
          DateTime.compare(expiry, now) == :gt -> :pending
          true -> :expired
        end

      nil ->
        :idle

      _ ->
        :unavailable
    end
  end

  defp current_attempt?(%{connection_id: nil, connection_version: nil}, nil), do: true

  defp current_attempt?(attempt, %ProviderConnection{} = current),
    do: attempt.connection_id == current.id and attempt.connection_version == current.auth_version

  defp current_attempt?(_, _), do: false

  defp availability(c, now) do
    cond do
      c.status == "disabled" ->
        :disabled

      c.status == "reauthorization_required" ->
        :reauthorization

      not is_nil(c.refresh_lease) and
          (is_nil(c.refresh_until) or DateTime.compare(c.refresh_until, now) != :gt) ->
        :reauthorization

      not is_nil(c.refresh_lease) ->
        :refreshing

      c.auth_mode == "oauth" and
          (is_nil(c.expires_at) or DateTime.compare(c.expires_at, now) != :gt) ->
        :expired

      Enum.any?(["storefront", "admin"], &ProfileProof.valid?(c, &1)) ->
        :ready

      true ->
        :unverified
    end
  end
end
