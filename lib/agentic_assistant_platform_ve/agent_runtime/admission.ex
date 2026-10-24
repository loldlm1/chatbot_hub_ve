defmodule AgenticAssistantPlatformVe.AgentRuntime.Admission do
  @moduledoc "Short PostgreSQL transactions own execution, capacity and monotonically fenced leases."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Lease, Limits, Run, Scope}

  # A transaction-only gate, never held while tools, model calls or people run.
  # Financial/control mutations take this exclusively. Lease work, claims and
  # preparation share it, then lock root before child. Dedicated capacity locks
  # serialize only membership changes; heartbeat takes root then provider capacity.
  # A shared callback must never upgrade the global gate.
  @gate 7_866_359_101
  @root_capacity 7_866_359_102
  @provider_capacity 7_866_359_103

  def transaction(fun) when is_function(fun, 1) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [@gate], log: false)
      %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
      fun.(now)
    end)
  end

  def claim(scope, id) do
    shared_transaction(fn ->
      unless Limits.enabled?(), do: Repo.rollback(:runtime_disabled)
      Scope.lock!(scope)
      query = Scope.owned_query(Run, scope)

      candidate =
        Repo.one(from(r in query, where: r.id == ^id), log: false) ||
          Repo.rollback(:scope_unavailable)

      root = get_locked!(scope, candidate.root_id)
      run = if candidate.id == root.id, do: root, else: get_locked!(scope, id)
      %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
      deadlines = Scope.run!(run, now)
      unless run.status == "queued", do: Repo.rollback(:run_owned)
      if DateTime.compare(run.queued_until, now) != :gt, do: Repo.rollback(:queue_expired)

      # Contended root admission must release its connection for existing work.
      # Oban retries capacity_unavailable without extending the queue deadline.
      # Children only validate their locked parent and do not consume root slots.
      available? = is_nil(run.parent_id) && try_root_capacity!()
      %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
      require_authority!(deadlines, now)
      if DateTime.compare(run.queued_until, now) != :gt, do: Repo.rollback(:queue_expired)

      root_fence =
        if is_nil(run.parent_id) do
          unless available?, do: Repo.rollback(:capacity_unavailable)
          require_capacity!(scope, run.profile, now)
          run.fence + 1
        else
          unless root.status == "running" and DateTime.compare(root.lease_until, now) == :gt,
            do: Repo.rollback(:stale_execution)

          root.fence
        end

      token = Ecto.UUID.generate()

      active_until =
        DateTime.add(now, run.remaining_active_ms || Limits.active_ms(run.profile), :millisecond)

      run =
        update!(run, %{
          status: "running",
          fence: run.fence + 1,
          lease_token: token,
          lease_until:
            min_time(DateTime.add(now, Limits.get(:lease_ms), :millisecond), active_until),
          active_until: active_until,
          approval_until: nil
        })

      %Lease{
        scope: scope,
        run_id: run.id,
        root_id: run.root_id,
        fence: run.fence,
        token: token,
        root_fence: root_fence
      }
    end)
  end

  def with_lease(%Lease{} = lease, fun) when is_function(fun, 2) do
    with_lease(lease, fn run, now, _guard -> fun.(run, now) end)
  end

  def with_lease(%Lease{} = lease, fun) when is_function(fun, 3) do
    shared_transaction(fn ->
      {run, now, guard} = validate!(lease)
      fun.(run, now, guard)
    end)
  end

  defp shared_transaction(fun) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [@gate], log: false)
      fun.()
    end)
  end

  defp lock_root_capacity!,
    do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [@root_capacity], log: false)

  defp try_root_capacity! do
    %{rows: [[available?]]} =
      Repo.query!("SELECT pg_try_advisory_xact_lock($1)", [@root_capacity], log: false)

    available?
  end

  @doc false
  # Requires the shared global gate and root row first; held until commit.
  def lock_provider_capacity!,
    do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [@provider_capacity], log: false)

  defp validate!(%Lease{} = lease) do
    unless Limits.enabled?(), do: Repo.rollback(:runtime_disabled)
    Scope.lock!(lease.scope)
    root = get_locked!(lease.scope, lease.root_id)
    run = if lease.run_id == root.id, do: root, else: get_locked!(lease.scope, lease.run_id)
    # Locks can wait past a deadline. Never validate using a pre-wait timestamp.
    %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)

    valid =
      run.status == "running" and run.root_id == lease.root_id and
        run.fence == lease.fence and run.lease_token == lease.token and
        not is_nil(run.lease_until) and DateTime.compare(run.lease_until, now) == :gt and
        not is_nil(run.active_until) and DateTime.compare(run.active_until, now) == :gt

    unless valid, do: Repo.rollback(:stale_execution)
    AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.current!(run, now)
    deadlines = Scope.run!(run, now)

    if run.parent_id do
      unless root.status == "running" and root.fence == lease.root_fence and
               DateTime.compare(root.lease_until, now) == :gt and
               DateTime.compare(root.active_until, now) == :gt,
             do: Repo.rollback(:stale_execution)
    end

    guard = %{run: run, root: root, deadlines: deadlines}
    {run, refresh!(guard), guard}
  end

  @doc false
  # Valid only inside the transaction holding these root and authority locks.
  # Reuse locked facts after later locks rather than repeating authorization SQL.
  def refresh!(%{run: run, root: root, deadlines: deadlines}) do
    %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
    require_live!(run, now)
    if run.parent_id, do: require_live!(root, now)
    AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.current!(run, now)

    require_authority!(deadlines, now)
    now
  end

  defp require_authority!(deadlines, now) do
    Enum.each(deadlines, fn {reason, expiry} ->
      unless expiry && DateTime.compare(expiry, now) == :gt, do: Repo.rollback(reason)
    end)
  end

  defp require_live!(run, now) do
    unless run.lease_until && run.active_until &&
             DateTime.compare(run.lease_until, now) == :gt &&
             DateTime.compare(run.active_until, now) == :gt,
           do: Repo.rollback(:stale_execution)
  end

  def consume(%Lease{} = lease, counter) when counter in [:provider_calls, :tool_calls] do
    with_lease(lease, fn run, _now -> consume!(run, counter) end)
  end

  @doc false
  def consume!(run, counter) when counter in [:provider_calls, :tool_calls] do
    root = get_locked!(Scope.of(run), run.root_id)

    limit =
      if counter == :provider_calls,
        do: Limits.calls(root.profile),
        else: Limits.tools(root.profile)

    current = Map.fetch!(root, counter)
    if current >= limit, do: Repo.rollback(:root_budget_exhausted)
    update!(root, %{counter => current + 1})
  end

  def heartbeat(%Lease{} = lease) do
    with_lease(lease, fn run, _now, guard ->
      # Renewal changes the expiry-filtered membership counted by both allocators.
      lock_root_capacity!()
      lock_provider_capacity!()
      now = refresh!(guard)

      run =
        update!(run, %{
          lease_until:
            min_time(DateTime.add(now, Limits.get(:lease_ms), :millisecond), run.active_until)
        })

      AgenticAssistantPlatformVe.AgentRuntime.Inference.Router.heartbeat!(run)
      run
    end)
  end

  def recover(scope, id) do
    transaction(fn now ->
      recover!(scope, id, now)
    end)
  end

  @doc false
  def recover!(scope, id, now) do
    Scope.lock!(scope)
    run = get_locked!(scope, id)

    unless run.status == "running" and DateTime.compare(run.lease_until, now) != :gt,
      do: Repo.rollback(:run_owned)

    cond do
      AgenticAssistantPlatformVe.AgentRuntime.Admin.EffectLedger.held?(run) ->
        AgenticAssistantPlatformVe.AgentRuntime.Admin.EffectLedger.hold!(run)

      DateTime.compare(run.active_until, now) != :gt ->
        AgenticAssistantPlatformVe.AgentRuntime.cancel_tree!(run, "expired")
        Repo.get!(Run, run.id, log: false)

      true ->
        if is_nil(run.parent_id) do
          Repo.update_all(
            from(r in Run,
              where:
                r.parent_id == ^run.id and
                  r.status in ["queued", "running", "awaiting_approval", "blocked_unknown"]
            ),
            [set: [status: "cancelled", lease_token: nil, lease_until: nil], inc: [fence: 1]],
            log: false
          )
        end

        run =
          update!(run, %{
            status: "queued",
            fence: run.fence + 1,
            lease_token: nil,
            lease_until: nil,
            remaining_active_ms: DateTime.diff(run.active_until, now, :millisecond),
            queued_until:
              min_time(
                DateTime.add(now, Limits.queue_ms(run.profile), :millisecond),
                run.active_until
              )
          })

        AgenticAssistantPlatformVe.AgentRuntime.enqueue_job!(run)
        run
    end
  end

  def get_locked!(scope, id) do
    query = Scope.owned_query(Run, scope)

    Repo.one(from(r in query, where: r.id == ^id, lock: "FOR UPDATE"), log: false) ||
      Repo.rollback(:scope_unavailable)
  end

  def update!(run, attrs), do: run |> Ecto.Changeset.change(attrs) |> Repo.update!(log: false)
  def min_time(a, b), do: if(DateTime.compare(a, b) == :gt, do: b, else: a)

  defp require_capacity!(scope, profile, now) do
    active =
      from(r in Run,
        where: r.status == "running" and r.lease_until > ^now and is_nil(r.parent_id)
      )

    limit = if profile == "admin", do: Limits.get(:admin_roots), else: Limits.get(:store_roots)

    scoped =
      case scope do
        {:tenant, id} -> dynamic([r], r.tenant_id == ^id and is_nil(r.organization_id))
        {:organization, id} -> dynamic([r], r.organization_id == ^id and is_nil(r.tenant_id))
      end

    selection = %{
      total: dynamic([r], count(r.id)),
      scoped: dynamic([r], filter(count(r.id), ^scoped))
    }

    counts =
      Repo.one(
        from(r in active,
          where: r.profile == ^profile,
          select: ^selection
        ),
        log: false
      )

    scope_limit =
      if profile == "admin",
        do: Limits.get(:admin_scope_roots),
        else: Limits.get(:store_scope_roots)

    if counts.total >= limit or counts.scoped >= scope_limit,
      do: Repo.rollback(:capacity_unavailable)
  end
end
