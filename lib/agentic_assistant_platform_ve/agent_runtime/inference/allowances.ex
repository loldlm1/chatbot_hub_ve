defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Allowances.Policy do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:tenant_id, :integer, autogenerate: false}
  schema "agent_fallback_policies" do
    field :enabled, :boolean, default: false
    timestamps(type: :utc_datetime_usec)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Allowances.Bucket do
  @moduledoc false
  use Ecto.Schema

  schema "agent_allowance_buckets" do
    field :tenant_id, :integer
    field :period, :date
    field :limit_micros, :integer, default: 10_000_000
    field :spent_micros, :integer, default: 0
    field :held_micros, :integer, default: 0
    timestamps(type: :utc_datetime_usec)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Allowances do
  @moduledoc "Owner-enabled UTC monthly allowance with unresolved prior-period liabilities."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run, Scope}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    Dispatch,
    ProviderConnection,
    Reservation
  }

  alias __MODULE__.{Policy, Bucket}

  def status(ref, scope), do: owner(ref, scope, fn id, now -> public!(id, now) end)

  def configure(ref, scope, enabled) when is_boolean(enabled) do
    owner(ref, scope, fn id, now ->
      policy = Repo.get(Policy, id, log: false) || %Policy{tenant_id: id}
      policy |> Ecto.Changeset.change(enabled: enabled) |> Repo.insert_or_update!(log: false)
      public!(id, now)
    end)
  end

  def configure(_, _, _), do: {:error, :invalid_allowance}

  @doc false
  def enabled!({:tenant, id}) do
    unless Repo.exists?(from(p in Policy, where: p.tenant_id == ^id and p.enabled), log: false),
      do: Repo.rollback(:fallback_disabled)

    :ok
  end

  def enabled!(_), do: Repo.rollback(:fallback_unavailable)

  @doc false
  def dispatchable!({:tenant, id} = scope) do
    enabled!(scope)

    if Repo.exists?(
         from(r in Reservation,
           join: b in Bucket,
           on: b.id == r.bucket_id,
           where:
             b.tenant_id == ^id and
               (fragment("?->>'conflict' = 'true'", r.pricing) or
                  fragment("?->>'qualification_breach' = 'true'", r.pricing))
         ),
         log: false
       ),
       do: Repo.rollback(:allowance_reconciliation_required)

    :ok
  end

  def dispatchable!(_), do: Repo.rollback(:fallback_unavailable)

  @doc false
  def reserve!(run, dispatch, connection, quote, now) do
    actual_run = Repo.get!(Run, run.id, log: false)
    dispatch = Repo.get!(Dispatch, dispatch.id, log: false)
    connection = Repo.get!(ProviderConnection, connection.id, log: false)
    scope = Scope.of(run)

    unless Scope.of(actual_run) == scope and Scope.of(connection) == scope and
             dispatch.run_id == actual_run.id and dispatch.root_id == actual_run.root_id and
             dispatch.provider == "openrouter" and connection.provider == "openrouter" and
             dispatch.connection_id == connection.id and
             dispatch.auth_version == connection.auth_version,
           do: Repo.rollback(:reservation_scope_mismatch)

    dispatchable!(scope)
    bucket = bucket!(run.tenant_id, now)
    unless available!(bucket) >= quote.micros, do: Repo.rollback(:allowance_exhausted)
    update!(bucket, held_micros: bucket.held_micros + quote.micros)

    Repo.insert!(
      %Reservation{
        dispatch_id: dispatch.id,
        bucket_id: bucket.id,
        reserved_micros: quote.micros,
        encrypted_credentials: connection.encrypted_credentials,
        pricing: Map.put(quote.qualification, "qualified_max_micros", quote.micros)
      },
      log: false
    )
  end

  @doc false
  def settle!(dispatch_id, actual, source \\ :usage) when is_integer(actual) and actual >= 0 do
    reservation =
      Repo.get(Reservation, dispatch_id, log: false) || Repo.rollback(:reservation_missing)

    cond do
      reservation.pricing["generation_conflict"] == true ->
        :conflict

      reservation.status == "settled" and reservation.actual_micros == actual ->
        :ok

      reservation.status == "settled" ->
        quarantine!(reservation, actual, "conflict")

      reservation.status == "held" and reservation.pricing["conflict"] == true and
          source != :authoritative ->
        :conflict

      reservation.status != "held" ->
        Repo.rollback(:settlement_conflict)

      true ->
        bucket = Repo.get!(Bucket, reservation.bucket_id, log: false)

        update!(bucket,
          held_micros: bucket.held_micros - reservation.reserved_micros,
          spent_micros: bucket.spent_micros + actual
        )

        breached =
          reservation.pricing["qualification_breach"] == true or
            actual >
              Map.get(reservation.pricing, "qualified_max_micros", reservation.reserved_micros)

        pricing = Map.delete(reservation.pricing, "conflict")
        pricing = if breached, do: Map.put(pricing, "qualification_breach", true), else: pricing

        update!(reservation,
          status: "settled",
          actual_micros: actual,
          encrypted_credentials: nil,
          pricing: pricing
        )

        if breached, do: :qualification_breach, else: :ok
    end
  end

  @doc false
  def quarantine_generation!(dispatch_id, actual) do
    reservation = Repo.get!(Reservation, dispatch_id, log: false)
    quarantine!(reservation, actual || 0, "generation_conflict")
  end

  defp quarantine!(reservation, actual, reason) do
    bucket = Repo.get!(Bucket, reservation.bucket_id, log: false)
    hold = max(reservation.reserved_micros, max(reservation.actual_micros || 0, actual))
    previous_hold = if reservation.status == "held", do: reservation.reserved_micros, else: 0
    previous_spent = if reservation.status == "settled", do: reservation.actual_micros, else: 0

    update!(bucket,
      held_micros: bucket.held_micros - previous_hold + hold,
      spent_micros: bucket.spent_micros - previous_spent
    )

    dispatch = Repo.get!(Dispatch, reservation.dispatch_id, log: false)
    connection = Repo.get!(ProviderConnection, dispatch.connection_id, log: false)

    credentials =
      reservation.encrypted_credentials ||
        if connection.auth_version == dispatch.auth_version, do: connection.encrypted_credentials

    update!(reservation,
      status: "held",
      actual_micros: nil,
      reserved_micros: hold,
      encrypted_credentials: credentials,
      pricing: reservation.pricing |> Map.put("conflict", true) |> Map.put(reason, true)
    )

    :conflict
  end

  @doc false
  def release_unsent!(dispatch_id) do
    case Repo.get(Reservation, dispatch_id, log: false) do
      %Reservation{status: "held"} = r ->
        bucket = Repo.get!(Bucket, r.bucket_id, log: false)
        update!(bucket, held_micros: bucket.held_micros - r.reserved_micros)
        update!(r, status: "released", encrypted_credentials: nil)

      _ ->
        :ok
    end
  end

  defp owner(ref, scope, fun) do
    Admission.transaction(fn now ->
      Connections.authorize_owner!(ref)
      Scope.lock!(scope)

      case scope do
        {:tenant, id} -> fun.(id, now)
        _ -> Repo.rollback(:fallback_unavailable)
      end
    end)
  end

  defp public!(id, now) do
    policy = Repo.get(Policy, id, log: false)
    bucket = bucket!(id, now)

    %{
      enabled: not is_nil(policy) and policy.enabled,
      period: bucket.period,
      limit_micros: bucket.limit_micros,
      spent_micros: bucket.spent_micros,
      held_micros: bucket.held_micros,
      available_micros: max(available!(bucket), 0)
    }
  end

  defp bucket!(id, now) do
    period = now |> DateTime.to_date() |> Date.beginning_of_month()

    Repo.get_by(Bucket, [tenant_id: id, period: period], log: false) ||
      Repo.insert!(%Bucket{tenant_id: id, period: period}, log: false)
  end

  defp available!(bucket) do
    older_held =
      Repo.one(
        from(b in Bucket,
          where: b.tenant_id == ^bucket.tenant_id and b.id != ^bucket.id,
          select: type(coalesce(sum(b.held_micros), 0), :integer)
        ),
        log: false
      )

    bucket.limit_micros - bucket.spent_micros - bucket.held_micros - older_held
  end

  defp update!(row, attrs), do: row |> Ecto.Changeset.change(attrs) |> Repo.update!(log: false)
end
