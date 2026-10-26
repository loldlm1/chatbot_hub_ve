defmodule AgenticAssistantPlatformVe.Chat.Recovery do
  @moduledoc "Settles abandoned work without replaying any possibly billed request."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Chat, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Assistant.{Run, RunRequest}
  alias AgenticAssistantPlatformVe.Chat.{SessionStore, Turn, TurnLifecycle, TurnStore}
  @private [log: false, telemetry_event: nil, timeout: 3_000]
  @worker "AgenticAssistantPlatformVe.Chat.Workers.TurnWorker"

  def run(opts \\ []) do
    if Keyword.has_key?(opts, :tenant_id) and
         not (is_integer(opts[:tenant_id]) and opts[:tenant_id] > 0) do
      {:error, :invalid_scope}
    else
      now = DateTime.utc_now(:second)
      runnable = runnable_query(now)

      pending =
        from q in RunRequest,
          where:
            q.tenant_id == parent_as(:run).tenant_id and
              q.run_id == parent_as(:run).id and q.status in ["reserved", "dispatched"]

      orphan =
        from r in Run,
          as: :run,
          where:
            r.tenant_id == parent_as(:turn).tenant_id and
              r.turn_public_id == parent_as(:turn).public_id and
              r.attempt <= parent_as(:turn).attempt_generation and
              (parent_as(:turn).status != "running" or
                 r.attempt < parent_as(:turn).attempt_generation) and
              (r.status == "running" or exists(subquery(pending)))

      query =
        from t in Turn,
          as: :turn,
          where:
            (t.status == "queued" and not exists(subquery(runnable))) or
              (t.status == "running" and t.deadline_at <= ^now) or exists(subquery(orphan)),
          order_by: t.id,
          limit: 200

      query =
        if is_integer(opts[:tenant_id]),
          do: where(query, [t], t.tenant_id == ^opts[:tenant_id]),
          else: query

      count =
        Repo.all(query, @private)
        |> Enum.count(fn turn ->
          case settle(turn, now) do
            {:ok, {true, failed}} ->
              if failed, do: Chat.cancel_active(failed)
              true

            _ ->
              false
          end
        end)

      {:ok, count}
    end
  end

  defp settle(candidate, now) do
    case Tenants.get_tenant(candidate.tenant_id) do
      nil ->
        {:error, :not_found}

      tenant ->
        scope = Tenants.scope_for_tenant(tenant)

        result =
          SessionStore.settle_locked(scope, candidate.chat_session_id, fn session ->
            turn = TurnStore.locked!(scope, session, candidate.id)

            if turn.status != candidate.status or turn.retry_count != candidate.retry_count or
                 turn.attempt_generation != candidate.attempt_generation,
               do: Repo.rollback(:stale_attempt)

            due =
              (turn.status == "running" and TurnLifecycle.deadline_due?(turn.deadline_at)) or
                (turn.status == "queued" and not runnable_job?(turn, now))

            if due do
              {true, abandon_locked!(scope, session, turn)}
            else
              {reconcile_locked!(scope, session, turn), nil}
            end
          end)

        case result do
          {:ok, {_, %Turn{} = failed}} -> Chat.EventStore.notify(failed)
          _ -> :ok
        end

        result
    end
  end

  @doc "Accounting-only repair under tenant/session/turn locks; preserves live current attempts."
  def reconcile_locked!(scope, session, %Turn{} = turn) do
    {runs, requests} = accounting_locked!(scope, session, turn, false)
    settle_accounting!(runs, requests)
  end

  @doc "Current-attempt abandonment under existing locks, before detail deletion or recovery."
  def abandon_locked!(scope, session, %Turn{} = turn, reason_override \\ nil) do
    {runs, requests} = accounting_locked!(scope, session, turn, true)

    current_ids =
      for r <- runs, turn.status == "running" and r.attempt == turn.attempt_generation, do: r.id

    ambiguous = Enum.any?(requests, &(&1.run_id in current_ids and not is_nil(&1.dispatched_at)))
    reason = reason_override || if(ambiguous, do: :ambiguous_send, else: :worker_lost)
    settle_accounting!(runs, requests)

    case TurnLifecycle.fail(scope, turn, reason) do
      {:ok, failed} -> failed
      {:error, error} -> Repo.rollback(error)
    end
  end

  defp accounting_locked!(scope, session, turn, include_current) do
    if turn.tenant_id != scope.tenant_id or turn.chat_session_id != session.id,
      do: Repo.rollback(:forbidden)

    max_attempt =
      if turn.status == "running" and not include_current,
        do: turn.attempt_generation - 1,
        else: turn.attempt_generation

    runs =
      Repo.all(
        from(r in Run,
          where:
            r.tenant_id == ^scope.tenant_id and r.turn_public_id == ^turn.public_id and
              r.attempt <= ^max_attempt,
          order_by: r.attempt,
          lock: "FOR UPDATE"
        ),
        @private
      )

    ids = Enum.map(runs, & &1.id)

    requests =
      Repo.all(
        from(r in RunRequest,
          where: r.tenant_id == ^scope.tenant_id and r.run_id in ^ids,
          order_by: [r.run_id, r.ordinal],
          lock: "FOR UPDATE"
        ),
        @private
      )

    {runs, requests}
  end

  defp runnable_query(now) do
    executing_cutoff = DateTime.add(now, -180)

    from j in Oban.Job,
      where:
        j.worker == ^@worker and
          fragment(
            "? @> jsonb_build_object('tenant_id', ?, 'chat_turn_id', ?, 'expected_generation', ?, 'retry_count', ?)",
            j.args,
            parent_as(:turn).tenant_id,
            parent_as(:turn).id,
            parent_as(:turn).attempt_generation,
            parent_as(:turn).retry_count
          ) and
          (j.state in ["available", "scheduled", "retryable"] or
             (j.state == "executing" and j.attempted_at > ^executing_cutoff))
  end

  defp runnable_job?(turn, now) do
    jobs = runnable_query(now)

    Repo.exists?(
      from(t in Turn, as: :turn, where: t.id == ^turn.id and exists(subquery(jobs))),
      @private
    )
  end

  defp settle_accounting!(runs, requests) do
    now = DateTime.utc_now()
    now = %{now | microsecond: {elem(now.microsecond, 0), 6}}
    pending = Enum.filter(requests, &(&1.status in ["reserved", "dispatched"]))

    for request <- pending do
      sent = not is_nil(request.dispatched_at)

      request
      |> Ecto.Changeset.change(
        status: if(sent, do: "ambiguous", else: "failed"),
        reason: if(sent, do: "ambiguous_send", else: "worker_lost"),
        completed_at: now
      )
      |> Repo.update!(@private)
    end

    running = Enum.filter(runs, &(&1.status == "running"))

    for run <- running do
      ambiguous = Enum.any?(requests, &(&1.run_id == run.id and not is_nil(&1.dispatched_at)))

      run
      |> Ecto.Changeset.change(
        status: if(ambiguous, do: "ambiguous", else: "failed"),
        completed_at: now
      )
      |> Repo.update!(@private)
    end

    pending != [] or running != []
  end
end
