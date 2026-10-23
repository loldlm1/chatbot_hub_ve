defmodule AgenticAssistantPlatformVe.AgentRuntime.Admission do
  @moduledoc "Short PostgreSQL transactions own execution, capacity and monotonically fenced leases."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Lease, Limits, Run, Scope}

  # A transaction-only gate, never held while tools, model calls or people run.
  # All admission mutations take this first, then scope, then root/run rows.
  @gate 7_866_359_101

  def transaction(fun) when is_function(fun, 1) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [@gate], log: false)
      %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
      fun.(now)
    end)
  end

  def claim(scope, id) do
    transaction(fn now ->
      unless Limits.enabled?(), do: Repo.rollback(:runtime_disabled)
      Scope.lock!(scope)
      run = get_locked!(scope, id)
      Scope.run!(run, now)
      unless run.status == "queued", do: Repo.rollback(:run_owned)
      if DateTime.compare(run.queued_until, now) != :gt, do: Repo.rollback(:queue_expired)

      root_fence =
        if is_nil(run.parent_id) do
          require_capacity!(scope, run.profile, now)
          run.fence + 1
        else
          root = get_locked!(scope, run.root_id)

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
    transaction(fn now -> fun.(validate!(lease, now), now) end)
  end

  def validate!(%Lease{} = lease, now) do
    unless Limits.enabled?(), do: Repo.rollback(:runtime_disabled)
    Scope.lock!(lease.scope)
    run = get_locked!(lease.scope, lease.run_id)

    valid =
      run.status == "running" and run.root_id == lease.root_id and
        run.fence == lease.fence and run.lease_token == lease.token and
        not is_nil(run.lease_until) and DateTime.compare(run.lease_until, now) == :gt and
        not is_nil(run.active_until) and DateTime.compare(run.active_until, now) == :gt

    unless valid, do: Repo.rollback(:stale_execution)
    AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.current!(run, now)
    Scope.run!(run, now)

    if run.parent_id do
      root = get_locked!(lease.scope, run.root_id)

      unless root.status == "running" and root.fence == lease.root_fence and
               DateTime.compare(root.lease_until, now) == :gt and
               DateTime.compare(root.active_until, now) == :gt,
             do: Repo.rollback(:stale_execution)
    end

    run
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
    with_lease(lease, fn run, now ->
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

    if Repo.aggregate(from(r in active, where: r.profile == ^profile), :count, log: false) >=
         limit,
       do: Repo.rollback(:capacity_unavailable)

    scoped = Scope.owned_query(active, scope)

    scope_limit =
      if profile == "admin",
        do: Limits.get(:admin_scope_roots),
        else: Limits.get(:store_scope_roots)

    if Repo.aggregate(from(r in scoped, where: r.profile == ^profile), :count, log: false) >=
         scope_limit,
       do: Repo.rollback(:capacity_unavailable)
  end
end
