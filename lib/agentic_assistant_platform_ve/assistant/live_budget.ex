defmodule AgenticAssistantPlatformVe.Assistant.LiveBudget do
  @moduledoc "Opt-in cumulative USD commitments at the actual wire boundary; never refunded or reset."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Tenants}
  alias AgenticAssistantPlatformVe.Assistant.{Audit, RunRequest}
  alias AgenticAssistantPlatformVe.Tenants.Scope
  @db [log: false, telemetry_event: nil, timeout: 3_000]
  @model "qwen/qwen3-30b-a3b-instruct-2507"

  defmodule Budget do
    @moduledoc false
    use Ecto.Schema
    @primary_key {:id, :string, autogenerate: false}
    schema "assistant_live_budgets" do
      field :tenant_id, :integer
      field :limit_usd, :decimal
      field :policy_hash, :string
      field :halted, :boolean, default: false
      timestamps(type: :utc_datetime_usec)
    end
  end

  defmodule Charge do
    @moduledoc false
    use Ecto.Schema
    @primary_key {:id, :binary_id, autogenerate: false}
    schema "assistant_live_charges" do
      field :budget_id, :string
      field :reserved_usd, :decimal
      field :reported_usd, :decimal
      timestamps(type: :utc_datetime_usec)
    end
  end

  def model, do: @model

  # Official endpoint ceilings: 262144 input + 235929 output at USD 0.10/0.30
  # per million = USD 0.0969931, rounded up. Commitments are never refunded.
  def provider_options do
    [
      openrouter_provider: %{
        only: ["nebius/fp8"],
        allow_fallbacks: false,
        require_parameters: true,
        max_price: %{prompt: 0.10, completion: 0.30, request: 0}
      },
      openrouter_usage: %{include: true}
    ]
  end

  def open(%Scope{} = scope, id, opts \\ []) do
    limit = Decimal.new(Keyword.get(opts, :limit, "1.00"))

    with true <- is_binary(id) and Regex.match?(~r/\A[A-Za-z0-9_-]{8,160}\z/, id),
         true <- Decimal.compare(limit, 0) == :gt and Decimal.compare(limit, 1) != :gt,
         {:ok, _} <- Tenants.ensure_active_scope(scope) do
      transaction(fn ->
        Repo.insert!(
          %Budget{
            id: id,
            tenant_id: scope.tenant_id,
            limit_usd: limit,
            policy_hash: policy_hash()
          },
          @db ++ [on_conflict: :nothing]
        )

        row =
          Repo.one(
            from(b in Budget, where: b.tenant_id == ^scope.tenant_id, lock: "FOR UPDATE"),
            @db
          )

        if is_nil(row) or row.id != id or not Decimal.equal?(row.limit_usd, limit) or
             row.policy_hash != policy_hash(),
           do: Repo.rollback(:acceptance_mismatch)

        %{id: row.id, tenant_id: row.tenant_id, policy_hash: row.policy_hash}
      end)
    else
      _ -> {:error, :acceptance_mismatch}
    end
  rescue
    _ -> {:error, :acceptance_mismatch}
  end

  # Presence is durable tenant policy, including competing nodes and later mode changes.
  # Only an explicitly authorized runner may claim or dispatch acceptance work.
  def authorize(scope, handle) do
    case Repo.one(from(b in Budget, where: b.tenant_id == ^scope.tenant_id), @db) do
      nil when is_nil(handle) ->
        :ok

      nil ->
        {:error, :accounting_unavailable}

      _ ->
        transaction(fn ->
          owned!(scope, handle)
          :ok
        end)
        |> result()
    end
  rescue
    _ -> {:error, :accounting_unavailable}
  catch
    _, _ -> {:error, :accounting_unavailable}
  end

  def dispatch(scope, handle, id) when is_binary(id) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope) do
      transaction(fn ->
        budget = owned!(scope, handle)
        reconcile_all!(scope, budget)
        rows = charges(budget)
        committed = Enum.reduce(rows, Decimal.new(0), &Decimal.add(&1.reserved_usd, &2))

        if Repo.get!(Budget, budget.id, @db).halted or Enum.any?(rows, &is_nil(&1.reported_usd)) or
             Decimal.compare(Decimal.add(committed, "0.10"), budget.limit_usd) == :gt,
           do: Repo.rollback(:accounting_unavailable)

        request =
          Repo.one(
            from(r in RunRequest, where: r.id == ^id and r.tenant_id == ^scope.tenant_id),
            @db
          )

        if is_nil(request) or request.provider != "openrouter" or request.model != @model,
          do: Repo.rollback(:accounting_unavailable)

        # Ledger -> Run -> Request; denial rolls back dispatch and commitment.
        case Audit.mark_dispatched(scope, id) do
          {:ok, _} -> :ok
          _ -> Repo.rollback(:accounting_unavailable)
        end

        Repo.insert!(
          %Charge{id: id, budget_id: budget.id, reserved_usd: Decimal.new("0.10")},
          @db
        )

        :ok
      end)
      |> result()
    else
      _ -> {:error, :accounting_unavailable}
    end
  end

  def dispatch(_, _, _), do: {:error, :accounting_unavailable}

  # Direct callbacks, never through Guard; late receipts survive tenant suspension.
  def reconcile(scope, handle, _id) do
    transaction(fn ->
      budget = owned!(scope, handle)
      reconcile_all!(scope, budget)
      :ok
    end)
    |> result()
  end

  def status(scope, handle) do
    transaction(fn ->
      budget = owned!(scope, handle)
      reconcile_all!(scope, budget)
      rows = charges(budget)

      %{
        committed_usd: Enum.reduce(rows, Decimal.new(0), &Decimal.add(&1.reserved_usd, &2)),
        reported_usd:
          Enum.reduce(rows, Decimal.new(0), &Decimal.add(&1.reported_usd || Decimal.new(0), &2)),
        requests: length(rows),
        unresolved: Enum.count(rows, &is_nil(&1.reported_usd)),
        halted: Repo.get!(Budget, budget.id, @db).halted
      }
    end)
  end

  defp reconcile_all!(scope, budget) do
    for charge <- charges(budget) do
      request =
        Repo.one(
          from(r in RunRequest, where: r.id == ^charge.id and r.tenant_id == ^scope.tenant_id),
          @db
        )

      if request && request.status in ~w(completed failed cancelled ambiguous) &&
           request.provider_cost do
        cost =
          if charge.reported_usd,
            do: Decimal.max(request.provider_cost, charge.reported_usd),
            else: request.provider_cost

        if Decimal.compare(cost, charge.reserved_usd) == :gt do
          Repo.update!(Ecto.Changeset.change(budget, halted: true), @db)
        end

        Repo.update!(Ecto.Changeset.change(charge, reported_usd: cost), @db)
      end
    end
  end

  defp charges(budget), do: Repo.all(from(c in Charge, where: c.budget_id == ^budget.id), @db)

  defp owned!(%Scope{tenant_id: tenant, tenant_public_id: public_id}, %{
         tenant_id: tenant,
         id: id,
         policy_hash: hash
       }) do
    unless Repo.exists?(
             from(t in AgenticAssistantPlatformVe.Tenants.Tenant,
               where: t.id == ^tenant and t.public_id == ^public_id
             ),
             @db
           ),
           do: Repo.rollback(:accounting_unavailable)

    row =
      Repo.one(
        from(b in Budget, where: b.id == ^id and b.tenant_id == ^tenant, lock: "FOR UPDATE"),
        @db
      )

    if row && row.policy_hash == hash && hash == policy_hash(),
      do: row,
      else: Repo.rollback(:accounting_unavailable)
  end

  defp owned!(_, _), do: Repo.rollback(:accounting_unavailable)

  @doc false
  def policy_hash,
    do:
      :crypto.hash(
        :sha256,
        :erlang.term_to_binary({@model, provider_options(), "USD", "0.10"}, [:deterministic])
      )
      |> Base.encode16(case: :lower)

  defp result({:ok, :ok}), do: :ok
  defp result(_), do: {:error, :accounting_unavailable}

  defp transaction(fun) do
    Repo.transaction(fun, @db)
  rescue
    _ -> {:error, :accounting_unavailable}
  catch
    _, _ -> {:error, :accounting_unavailable}
  end
end
