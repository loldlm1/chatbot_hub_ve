defmodule AgenticAssistantPlatformVe.Assistant.Audit do
  @moduledoc "Closed run/request accounting. No prompts, tool data, raw errors or inferred charges."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Assistant.{Run, RunRequest}
  alias AgenticAssistantPlatformVe.Providers.{Model, UsageReceipt}
  alias AgenticAssistantPlatformVe.{Repo, Tenants}
  alias AgenticAssistantPlatformVe.Tenants.{Scope, Tenant}
  @db [log: false, telemetry_event: nil, timeout: 3_000]
  @terminal [:completed, :failed, :cancelled, :ambiguous]

  def start(scope, attrs) when is_map(attrs) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope) do
      attrs =
        Map.take(attrs, [:session_public_id, :turn_public_id, :attempt, :config_hash])
        |> Map.put(:tenant_id, scope.tenant_id)

      insert(Run.changeset(%Run{}, attrs))
    end
  end

  def reserve_request(scope, run_id, model, purpose) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope) do
      mutate_run(scope, run_id, fn run ->
        cond do
          run.status != "running" ->
            Repo.rollback(:run_not_active)

          not match?(%Model{tenant_id: id} when id == scope.tenant_id, model) ->
            Repo.rollback(:forbidden)

          purpose not in [:answer, :summary] ->
            Repo.rollback(:invalid_metadata)

          true ->
            count =
              Repo.aggregate(from(r in RunRequest, where: r.run_id == ^run.id), :count, :id, @db)

            if count >= 8, do: Repo.rollback(:request_limit)

            attrs = %{
              run_id: run.id,
              tenant_id: scope.tenant_id,
              ordinal: count + 1,
              connection_id: model.connection_id,
              provider: Atom.to_string(model.provider),
              model: model.model,
              purpose: Atom.to_string(purpose)
            }

            persist!(RunRequest.changeset(%RunRequest{}, attrs))
        end
      end)
    end
  end

  @doc "Bounded 90-day safe-accounting pruning; no conversation-detail foreign key."
  def prune(cutoff, opts \\ []) do
    if Keyword.has_key?(opts, :tenant_id) and
         not (is_integer(opts[:tenant_id]) and opts[:tenant_id] > 0) do
      {:error, :invalid_scope}
    else
      query =
        from(r in Run,
          where: r.inserted_at < ^cutoff,
          order_by: [asc: r.inserted_at, asc: r.id],
          limit: 1000
        )

      query =
        if is_integer(opts[:tenant_id]),
          do: where(query, [r], r.tenant_id == ^opts[:tenant_id]),
          else: query

      if opts[:dry_run] do
        {:ok, Repo.aggregate(query, :count, :id, @db)}
      else
        ids = Repo.all(select(query, [r], r.id), @db)
        {count, _} = Repo.delete_all(from(r in Run, where: r.id in ^ids), @db)
        {:ok, count}
      end
    end
  end

  def get_request(%Scope{} = scope, id) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope), do: fetch_request(scope, id, false)
  rescue
    _ -> {:error, :accounting_unavailable}
  end

  def mark_dispatched(scope, id) do
    transaction(fn ->
      verify_identity!(scope)

      request =
        case fetch_request(scope, id, false) do
          {:ok, request} -> request
          {:error, reason} -> Repo.rollback(reason)
        end

      run =
        Repo.one(
          from(r in Run,
            where: r.id == ^request.run_id and r.tenant_id == ^scope.tenant_id,
            lock: "FOR UPDATE"
          ),
          @db
        )

      if is_nil(run) or run.status != "running", do: Repo.rollback(:run_not_active)
      {:ok, request} = fetch_request(scope, id, true)
      if request.status != "reserved", do: Repo.rollback(:request_already_sent)

      persist!(
        RunRequest.changeset(request, %{status: "dispatched", dispatched_at: DateTime.utc_now()})
      )
    end)
  end

  # A trusted request-bound callback calls this directly, outside the Guard process.
  # It also accepts late facts for an already terminal/disabled tenant's owned request.
  def receipt(scope, id, values) do
    mutate_request(scope, id, fn request ->
      if is_nil(request.dispatched_at), do: Repo.rollback(:not_dispatched)
      provider = if request.provider == "openrouter", do: :openrouter, else: :openai
      fields = UsageReceipt.project(%{reported_usage: values}, provider)
      fields = Map.put(fields, :actual_model, UsageReceipt.actual_model(values[:actual_model]))
      fields = Map.reject(fields, fn {_key, value} -> is_nil(value) end)

      fields =
        Map.update(fields, :provider_cost, nil, &decimal/1)
        |> Map.reject(fn {_, v} -> is_nil(v) end)

      persist!(RunRequest.changeset(request, fields))
    end)
  end

  def finish_request(scope, id, status, reason \\ nil) when status in @terminal do
    mutate_request(scope, id, fn request ->
      target = Atom.to_string(status)

      if status == :completed and is_nil(request.dispatched_at),
        do: Repo.rollback(:not_dispatched)

      if request.status not in ["reserved", "dispatched", target],
        do: Repo.rollback(:already_terminal)

      if request.status == target do
        request
      else
        time = DateTime.utc_now()

        duration =
          if request.dispatched_at,
            do: max(DateTime.diff(time, request.dispatched_at, :millisecond), 0)

        persist!(
          RunRequest.changeset(request, %{
            status: target,
            reason: reason && Atom.to_string(reason),
            completed_at: time,
            duration_ms: duration
          })
        )
      end
    end)
  end

  def finish_run(scope, id, status, counters, opts \\ [])
      when status in @terminal and is_map(counters) do
    mutate_run(scope, id, fn run ->
      if run.status != "running", do: Repo.rollback(:already_terminal)

      case Keyword.get(opts, :execution_check, fn -> :ok end).() do
        :ok -> :ok
        {:error, reason} when is_atom(reason) -> Repo.rollback(reason)
        _ -> Repo.rollback(:accounting_unavailable)
      end

      attrs =
        Map.take(counters, [:tool_rounds, :tool_calls])
        |> Map.merge(%{status: Atom.to_string(status), completed_at: DateTime.utc_now()})

      persist!(Run.changeset(run, attrs))
    end)
  end

  defp mutate_run(%Scope{} = scope, id, fun) do
    transaction(fn ->
      verify_identity!(scope)

      case Repo.one(
             from(r in Run,
               where: r.id == ^id and r.tenant_id == ^scope.tenant_id,
               lock: "FOR UPDATE"
             ),
             @db
           ) do
        nil -> Repo.rollback(:not_found)
        run -> fun.(run)
      end
    end)
  end

  defp mutate_request(%Scope{} = scope, id, fun) do
    transaction(fn ->
      verify_identity!(scope)

      case fetch_request(scope, id, true) do
        {:ok, request} -> fun.(request)
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp verify_identity!(scope) do
    unless Repo.exists?(
             from(t in Tenant,
               where: t.id == ^scope.tenant_id and t.public_id == ^scope.tenant_public_id
             ),
             @db
           ),
           do: Repo.rollback(:forbidden)
  end

  defp fetch_request(scope, id, lock?) do
    query = from(r in RunRequest, where: r.id == ^id and r.tenant_id == ^scope.tenant_id)
    query = if lock?, do: lock(query, "FOR UPDATE"), else: query

    case Repo.one(query, @db) do
      nil -> {:error, :not_found}
      request -> {:ok, request}
    end
  end

  defp insert(changeset) do
    case Repo.insert(changeset, @db) do
      {:ok, record} -> {:ok, record}
      {:error, _} -> {:error, :invalid_metadata}
    end
  rescue
    _ -> {:error, :accounting_unavailable}
  end

  defp persist!(changeset) do
    case Repo.insert_or_update(changeset, @db) do
      {:ok, record} -> record
      {:error, _} -> Repo.rollback(:invalid_metadata)
    end
  end

  defp transaction(fun) do
    Repo.transaction(fun, @db)
  rescue
    _ -> {:error, :accounting_unavailable}
  catch
    :exit, _ -> {:error, :accounting_unavailable}
  end

  defp decimal(value) when is_integer(value), do: Decimal.new(value)
  defp decimal(value) when is_float(value), do: Decimal.from_float(value)
end
