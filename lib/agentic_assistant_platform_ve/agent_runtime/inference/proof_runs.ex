defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProofRuns.Binding do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:run_id, Ecto.UUID, autogenerate: false}
  schema "agent_profile_proof_runs" do
    field :connection_id, :integer
    field :owner_id, :integer
    field :session_id, :integer
    field :auth_version, :integer
    field :selection_digest, :binary
    field :expires_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProofRuns do
  @moduledoc "Owner-initiated exact-profile proof with durable authority independent of graph state."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo, Accounts.UserToken}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Lease, Limits, Run, Scope}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    Dispatch,
    ProfileProof,
    ProviderConnection
  }

  alias __MODULE__.Binding

  def enqueue(%Connections.OwnerSession{} = ref, scope, connection_id, profile)
      when is_integer(connection_id) and profile in ["storefront", "admin"] do
    Admission.transaction(fn now ->
      unless Limits.enabled?(), do: Repo.rollback(:runtime_disabled)
      Connections.authorize_owner!(ref)
      attrs = Scope.lock!(scope)
      connection = connection!(scope, connection_id)
      selection = connection.selections[profile]
      unless valid_selection?(selection), do: Repo.rollback(:profile_unselected)
      key = "proof:#{connection.id}:#{profile}"

      current =
        Repo.one(
          from(r in Run,
            where:
              r.conversation_key == ^key and
                r.status in ["queued", "running", "awaiting_approval", "blocked_unknown"],
            lock: "FOR UPDATE"
          ),
          log: false
        )

      if current do
        binding = Repo.get!(Binding, current.id, log: false)

        if binding.auth_version == connection.auth_version and
             binding.selection_digest == ProfileProof.digest(selection) and
             binding.owner_id == ref.owner_id and binding.session_id == ref.session_id and
             DateTime.compare(binding.expires_at, now) == :gt do
          current
        else
          AgentRuntime.cancel_tree!(current, "cancelled")
          insert!(attrs, ref, connection, profile, key, now)
        end
      else
        insert!(attrs, ref, connection, profile, key, now)
      end
    end)
  end

  def enqueue(_, _, _, _), do: {:error, :unauthorized}

  @doc false
  def authorize!(%Run{purpose: "proof"} = run, connection, now) do
    binding = Repo.get(Binding, run.id, log: false) || Repo.rollback(:provider_unverified)

    unless is_nil(run.parent_id) and run.root_id == run.id and
             Scope.of(run) == Scope.of(connection) and
             binding.connection_id == connection.id and
             binding.auth_version == connection.auth_version and
             binding.selection_digest ==
               ProfileProof.digest(connection.selections[run.profile] || %{}) and
             DateTime.compare(binding.expires_at, now) == :gt,
           do: Repo.rollback(:provider_unverified)

    session = Repo.get(UserToken, binding.session_id, log: false) || Repo.rollback(:unauthorized)

    Connections.authorize_owner!(%Connections.OwnerSession{
      owner_id: binding.owner_id,
      session_id: session.id,
      digest: session.token
    })

    :ok
  end

  def authorize!(_, _, _), do: Repo.rollback(:provider_unverified)

  def promote(%Lease{} = lease) do
    Admission.with_lease(lease, fn run, _now, guard ->
      binding = Repo.get(Binding, run.id, log: false) || Repo.rollback(:proof_incomplete)
      connection = connection!(lease.scope, binding.connection_id)
      authorize!(run, connection, Admission.refresh!(guard))
      now = Admission.refresh!(guard)
      authorize!(run, connection, now)
      digest = ProfileProof.digest(connection.selections[run.profile])

      dispatch =
        Repo.one(
          from(d in Dispatch,
            where:
              d.run_id == ^run.id and d.fence == ^run.fence and d.connection_id == ^connection.id and
                d.auth_version == ^connection.auth_version and d.selection_digest == ^digest and
                d.status in ["finished", "unknown"] and d.outcome == "completed" and
                not is_nil(d.attempt),
            order_by: [desc: d.inserted_at],
            limit: 1
          ),
          log: false
        ) || Repo.rollback(:proof_incomplete)

      proof = %{
        "completed" => true,
        "auth_version" => connection.auth_version,
        "selection_digest" => Base.encode16(digest, case: :lower),
        "dispatch_id" => dispatch.id,
        "proved_at" => DateTime.to_iso8601(now),
        "evidence" => "completed_requested_profile"
      }

      connection
      |> Ecto.Changeset.change(
        proofs: Map.put(connection.proofs, run.profile, proof),
        status: "ready"
      )
      |> Repo.update!(log: false)

      :ok
    end)
  end

  defp insert!(attrs, ref, connection, profile, key, now) do
    queued = Scope.owned_query(Run, Scope.of(connection))

    if Repo.aggregate(
         from(r in queued, where: r.status == "queued" and is_nil(r.parent_id)),
         :count,
         log: false
       ) >= Limits.get(:queue_roots),
       do: Repo.rollback(:queue_full)

    id = Ecto.UUID.generate()

    run =
      struct!(
        Run,
        Map.merge(attrs, %{
          id: id,
          root_id: id,
          profile: profile,
          purpose: "proof",
          selected_provider: connection.provider,
          conversation_key: key,
          queued_until: DateTime.add(now, Limits.queue_ms(profile), :millisecond)
        })
      )
      |> Repo.insert!(log: false)

    Repo.insert!(
      %Binding{
        run_id: id,
        connection_id: connection.id,
        owner_id: ref.owner_id,
        session_id: ref.session_id,
        auth_version: connection.auth_version,
        selection_digest: ProfileProof.digest(connection.selections[profile]),
        expires_at: DateTime.add(now, 900, :second)
      },
      log: false
    )

    AgentRuntime.enqueue_job!(run)
    run
  end

  defp connection!(scope, id) do
    owned = Scope.owned_query(ProviderConnection, scope)
    connection = Repo.one(from(c in owned, where: c.id == ^id, lock: "FOR UPDATE"), log: false)

    unless connection && connection.status in ["ready", "pending_proof"] &&
             connection.encrypted_credentials && is_nil(connection.refresh_lease),
           do: Repo.rollback(:provider_unverified)

    connection
  end

  defp valid_selection?(%{
         "model" => model,
         "reasoning" => reasoning,
         "context_window" => window
       }),
       do: is_binary(model) and is_binary(reasoning) and is_integer(window) and window > 0

  defp valid_selection?(_), do: false
end
