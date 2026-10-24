defmodule AgenticAssistantPlatformVe.AgentRuntime.LeaseConcurrencyTest do
  use ExUnit.Case, async: false
  @moduletag agent_cluster: true
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    CapacityFixtures,
    ClusterCase,
    Run,
    RunEvent
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Dispatch, Router, Settlement}

  setup do
    assert Repo.config()[:database] in [
             "agentic_assistant_platform_ve_test_codex_agent_capacity",
             "agentic_assistant_platform_ve_test_codex_agent_cluster"
           ]

    assert Repo.config()[:pool] == DBConnection.ConnectionPool
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    {:ok, tracker} = Agent.start(fn -> [] end)
    %{scope: scope} = CapacityFixtures.seed(6, tracker)
    owner = {:tenant, scope.tenant_id}

    on_exit(fn ->
      CapacityFixtures.cleanup(Agent.get(tracker, & &1))
      Agent.stop(tracker)
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)
    end)

    %{scope: scope, owner: owner, tracker: tracker}
  end

  test "a reserved dispatch starts while an unrelated lease callback is held", f do
    first = lease(f)
    second = lease(f)
    {:ok, permit} = Router.prepare(second, %{input_tokens: 100, max_tokens: 100})
    parent = self()

    holder =
      Task.async(fn ->
        Admission.with_lease(first, fn _, _ ->
          send(parent, :held)

          receive do
            :release -> :released
          after
            5_000 -> :fixture_timeout
          end
        end)
      end)

    assert_receive :held
    other = Task.async(fn -> Router.start(permit, second, "synthetic reserved send") end)
    result = Task.yield(other, 1_000)
    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder)
    if is_nil(result), do: Task.await(other)
    assert {:ok, {:ok, %{status: "in_flight"}}} = result
    assert Repo.get!(Run, second.run_id).provider_calls == 1
  end

  test "provider preparation progresses while an unrelated lease callback is held", f do
    first = lease(f)
    second = lease(f)

    assert {:ok, {:ok, %Dispatch.Permit{}}} =
             while_held(first, fn ->
               Router.prepare(second, %{input_tokens: 100, max_tokens: 100})
             end)
  end

  test "root admission progresses while an unrelated lease callback is held", f do
    first = lease(f)
    run = CapacityFixtures.storefront(%{scope: f.scope})

    assert {:ok, {:ok, %AgentRuntime.Lease{}}} =
             while_held(first, fn -> Admission.claim(f.owner, run.id) end)
  end

  test "a locked provider connection does not block another account's preparation", f do
    first = lease(f)
    other = CapacityFixtures.seed(7, f.tracker)
    second = lease(%{scope: other.scope, owner: {:tenant, other.scope.tenant_id}})

    connection =
      Repo.get_by!(AgentRuntime.Inference.ProviderConnection, tenant_id: f.scope.tenant_id)

    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          Repo.one!(
            from(c in AgentRuntime.Inference.ProviderConnection,
              where: c.id == ^connection.id,
              lock: "FOR UPDATE"
            ),
            log: false
          )

          send(parent, :held)

          receive do
            :release -> :released
          after
            5_000 -> raise "fixture_timeout"
          end
        end)
      end)

    assert_receive :held
    blocked = blocked_task(fn -> Router.prepare(first, %{input_tokens: 100, max_tokens: 100}) end)

    unrelated =
      Task.async(fn -> Router.prepare(second, %{input_tokens: 100, max_tokens: 100}) end)

    result = Task.yield(unrelated, 1_000)
    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder)
    assert {:ok, _} = Task.await(blocked)
    if is_nil(result), do: Task.await(unrelated)
    assert {:ok, {:ok, %Dispatch.Permit{}}} = result
  end

  test "a reused invocation racing across roots has only one owning run", f do
    leases = for _ <- 1..3, do: lease(f)
    invocation = "01020304-0506-4abc-8def-001122334455"
    values = [invocation, String.upcase(invocation), Ecto.UUID.dump!(invocation)]

    results =
      Enum.zip(leases, values)
      |> Enum.map(fn {lease, value} ->
        Task.async(fn ->
          Router.prepare(lease, %{input_tokens: 100, max_tokens: 100, invocation_id: value})
        end)
      end)
      |> Enum.map(&Task.await/1)

    assert Enum.count(results, &match?({:ok, %Dispatch.Permit{}}, &1)) == 1
    assert Enum.count(results, &(&1 == {:error, :scope_unavailable})) == 2
    assert Repo.aggregate(from(d in Dispatch, where: d.invocation_id == ^invocation), :count) == 1
  end

  test "OAuth expiry is rechecked after waiting for provider capacity", f do
    holder = lease(f)
    target = lease(f)

    connection =
      Repo.get_by!(AgentRuntime.Inference.ProviderConnection, tenant_id: f.scope.tenant_id)

    expiry = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.add(2, :second)

    connection
    |> Ecto.Changeset.change(
      auth_mode: "oauth",
      expires_at: expiry,
      encrypted_credentials: Jason.encode!(%{"access_token" => "SYNTHETIC-CAPACITY-OAUTH"})
    )
    |> Repo.update!(log: false)

    assert {:error, :provider_unverified} =
             behind_provider_gate(holder, expiry, fn ->
               Router.prepare(target, %{input_tokens: 100, max_tokens: 100})
             end)

    assert Repo.aggregate(from(d in Dispatch, where: d.run_id == ^target.run_id), :count) == 0
  end

  defp behind_provider_gate(lease, expiry, action) do
    parent = self()

    holder =
      Task.async(fn ->
        Admission.with_lease(lease, fn _, _ ->
          Admission.lock_provider_capacity!()
          send(parent, :held)

          receive do
            :release -> :released
          after
            5_000 -> raise "fixture_timeout"
          end
        end)
      end)

    assert_receive :held
    waiter = blocked_task(action)

    ClusterCase.await!(
      fn ->
        %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
        DateTime.compare(now, expiry) == :gt
      end,
      3_000
    )

    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder)
    Task.await(waiter)
  end

  defp blocked_task(action) do
    parent = self()

    task =
      Task.async(fn ->
        Repo.checkout(fn ->
          %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)
          send(parent, {:blocked_backend, pid})
          action.()
        end)
      end)

    assert_receive {:blocked_backend, pid}

    ClusterCase.await!(
      fn ->
        %{rows: [[waiting]]} =
          Repo.query!(
            "SELECT wait_event_type = 'Lock' FROM pg_stat_activity WHERE pid = $1",
            [pid],
            log: false
          )

        waiting == true
      end,
      2_000
    )

    task
  end

  test "an uncommitted heartbeat retains the last root slot after its old deadline", f do
    first = lease(f)
    queued = CapacityFixtures.storefront(%{scope: f.scope})

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      store_roots: 1
    )

    assert {:error, :capacity_unavailable} =
             across_renewal(first, fn -> Admission.claim(f.owner, queued.id) end, false)
  end

  test "a busy root allocator returns its connection without consuming queued work", f do
    first = lease(f)
    queued = CapacityFixtures.storefront(f)
    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          {:ok, _} = Admission.heartbeat(first)
          send(parent, :held)

          receive do
            :release -> :released
          after
            5_000 -> raise "fixture_timeout"
          end
        end)
      end)

    assert_receive :held
    contender = Task.async(fn -> Admission.claim(f.owner, queued.id) end)
    result = Task.yield(contender, 1_000)
    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder)
    if is_nil(result), do: Task.await(contender)
    assert {:ok, {:error, :capacity_unavailable}} = result
    current = Repo.get!(Run, queued.id)
    assert current.status == "queued"
    assert current.queued_until == queued.queued_until
    assert current.fence == queued.fence
    assert current.active_until == nil
    assert {:ok, _} = Admission.claim(f.owner, queued.id)
  end

  test "an uncommitted heartbeat retains the last provider slot after its old deadline", f do
    first = lease(f)
    second = lease(f)
    {:ok, _permit} = Router.prepare(first, %{input_tokens: 100, max_tokens: 100})

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      provider_slots: 1
    )

    assert {:error, :provider_capacity} =
             across_renewal(first, fn ->
               Router.prepare(second, %{input_tokens: 100, max_tokens: 100})
             end)
  end

  for limit <- [:store_roots, :store_scope_roots] do
    test "concurrent claims cannot exceed #{limit}", f do
      runs = for _ <- 1..2, do: CapacityFixtures.storefront(%{scope: f.scope})
      config = [enabled: true] |> Keyword.put(unquote(limit), 1)
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, config)

      results =
        runs
        |> Enum.map(fn run -> Task.async(fn -> Admission.claim(f.owner, run.id) end) end)
        |> Enum.map(&Task.await/1)

      assert Enum.count(results, &match?({:ok, %AgentRuntime.Lease{}}, &1)) == 1
      assert {:error, :capacity_unavailable} in results
    end
  end

  for limit <- [:provider_slots, :non_admin_provider_slots, :account_provider_slots] do
    test "concurrent preparations cannot exceed #{limit}", f do
      leases = for _ <- 1..2, do: lease(f)
      config = [enabled: true] |> Keyword.put(unquote(limit), 1)
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, config)

      results =
        leases
        |> Enum.map(fn lease ->
          Task.async(fn ->
            Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
          end)
        end)
        |> Enum.map(&Task.await/1)

      assert Enum.count(results, &match?({:ok, %Dispatch.Permit{}}, &1)) == 1
      assert {:error, :provider_capacity} in results
    end
  end

  test "a proof lease expiring behind provider configuration cannot promote", f do
    {lease, connection} = completed_proof(f)
    expiry = DateTime.add(DateTime.utc_now(), 1_000, :millisecond)
    Repo.update_all(from(r in Run, where: r.id == ^lease.run_id), set: [lease_until: expiry])

    assert {:error, :stale_execution} =
             behind_lock(
               AgentRuntime.Inference.ProviderConnection,
               connection.id,
               expiry,
               fn -> AgentRuntime.Inference.ProofRuns.promote(lease) end
             )

    refute AgentRuntime.Inference.ProfileProof.valid?(
             Repo.get!(AgentRuntime.Inference.ProviderConnection, connection.id),
             "storefront"
           )
  end

  test "a proof binding expiring behind provider configuration cannot promote", f do
    {lease, connection} = completed_proof(f)
    expiry = DateTime.add(DateTime.utc_now(), 1_000, :millisecond)

    Repo.update_all(
      from(b in AgentRuntime.Inference.ProofRuns.Binding, where: b.run_id == ^lease.run_id),
      set: [expires_at: expiry]
    )

    assert {:error, :provider_unverified} =
             behind_lock(
               AgentRuntime.Inference.ProviderConnection,
               connection.id,
               expiry,
               fn -> AgentRuntime.Inference.ProofRuns.promote(lease) end
             )

    refute AgentRuntime.Inference.ProfileProof.valid?(
             Repo.get!(AgentRuntime.Inference.ProviderConnection, connection.id),
             "storefront"
           )
  end

  defp completed_proof(f) do
    alias AgentRuntime.Inference.{Connections, ProofRuns, ProviderConnection}

    user =
      AgenticAssistantPlatformVe.AccountsFixtures.operator_fixture(%{
        email: "lease-proof-#{Ecto.UUID.generate()}@example.test"
      })

    on_exit(fn ->
      Repo.delete_all(
        from(t in AgenticAssistantPlatformVe.Accounts.UserToken,
          where: t.accounts_user_id == ^user.id
        ),
        log: false
      )

      Repo.delete!(user, log: false)
    end)

    {:ok, ref} =
      Connections.owner_session(
        AgenticAssistantPlatformVe.Accounts.generate_user_session_token(user)
      )

    connection = Repo.get_by!(ProviderConnection, tenant_id: f.scope.tenant_id)

    connection
    |> Ecto.Changeset.change(proofs: %{}, status: "pending_proof")
    |> Repo.update!(log: false)

    {:ok, run} = ProofRuns.enqueue(ref, f.owner, connection.id, "storefront")
    {:ok, lease} = Admission.claim(f.owner, run.id)
    {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
    {:ok, _} = Router.start(permit, lease, "synthetic proof")
    {:ok, _} = Settlement.close(permit, :completed)
    {lease, connection}
  end

  defp while_held(lease, action) do
    parent = self()

    holder =
      Task.async(fn ->
        Admission.with_lease(lease, fn _, _ ->
          send(parent, :held)

          receive do
            :release -> :released
          after
            5_000 -> raise "fixture_timeout"
          end
        end)
      end)

    assert_receive :held
    waiter = Task.async(action)
    result = Task.yield(waiter, 1_000)
    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder)
    if is_nil(result), do: Task.await(waiter)
    result
  end

  defp across_renewal(lease, action, waiting? \\ true) do
    expiry = DateTime.add(DateTime.utc_now(), 1_000, :millisecond)
    Repo.update_all(from(r in Run, where: r.id == ^lease.run_id), set: [lease_until: expiry])

    Repo.update_all(from(d in Dispatch, where: d.run_id == ^lease.run_id),
      set: [permit_until: expiry]
    )

    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          {:ok, _} = Admission.heartbeat(lease)
          send(parent, :renewed)

          receive do
            :release -> :released
          after
            5_000 -> raise "fixture_timeout"
          end
        end)
      end)

    assert_receive :renewed

    ClusterCase.await!(fn ->
      %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
      DateTime.compare(now, expiry) == :gt
    end)

    waiter = Task.async(action)
    # Admission cannot observe a free slot while a renewal is uncommitted.
    result = Task.yield(waiter, 250)
    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder)

    if waiting?,
      do: assert(is_nil(result)),
      else: assert(match?({:ok, {:error, :capacity_unavailable}}, result))

    case result do
      nil -> Task.await(waiter)
      {:ok, value} -> value
    end
  end

  test "the same prepared permit has one sender and cannot be released after send", f do
    lease = lease(f)
    {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
    outcomes = for _ <- 1..2, do: Task.async(fn -> Router.start(permit, lease, "synthetic") end)
    results = Enum.map(outcomes, &Task.await/1)
    assert Enum.count(results, &match?({:ok, %{status: "in_flight"}}, &1)) == 1
    assert {:error, :dispatch_consumed} in results
    assert {:error, :dispatch_may_have_been_sent} = Settlement.release_unsent(permit)
    assert Repo.get!(Run, lease.run_id).provider_calls == 1
    assert Repo.get!(Dispatch, permit.id).attempt == 1
  end

  test "racing unsent release and send never releases a sent dispatch", f do
    lease = lease(f)
    {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
    sender = Task.async(fn -> Router.start(permit, lease, "synthetic") end)
    releaser = Task.async(fn -> Settlement.release_unsent(permit) end)
    sent = Task.await(sender)
    released = Task.await(releaser)

    case sent do
      {:ok, %{status: "in_flight"}} ->
        assert {:error, :dispatch_may_have_been_sent} = released
        assert Repo.get!(Run, lease.run_id).provider_calls == 1

      {:error, :dispatch_consumed} ->
        assert {:ok, %{status: "released"}} = released
        assert Repo.get!(Run, lease.run_id).provider_calls == 0
    end
  end

  test "parent completion waits for child accounting and fences late child work", f do
    %{run: root} = AgentRuntime.AdminFixtures.enqueue(f.owner)
    {:ok, parent_lease} = Admission.claim(f.owner, root.id)
    {:ok, child} = AgentRuntime.enqueue_child(parent_lease)
    {:ok, child_lease} = Admission.claim(f.owner, child.id)
    parent = self()

    child_task =
      Task.async(fn ->
        Admission.with_lease(child_lease, fn run, _ ->
          send(parent, :held)

          receive do
            :release -> Admission.consume!(run, :tool_calls)
          after
            5_000 -> :fixture_timeout
          end
        end)
      end)

    assert_receive :held
    finisher = Task.async(fn -> AgentRuntime.finish(parent_lease, "failed") end)
    waiting = Task.yield(finisher, 100)
    send(child_task.pid, :release)
    assert {:ok, %{tool_calls: 1}} = Task.await(child_task)
    assert {:ok, %{status: "failed"}} = Task.await(finisher)
    assert is_nil(waiting)
    assert Repo.get!(Run, child.id).status == "failed"

    assert {:error, :stale_execution} =
             AgentRuntime.emit(child_lease, "status", %{"status" => "late"})

    assert Repo.get!(Run, root.id).tool_calls == 1
  end

  test "different conversations progress while another lease callback holds its transaction", f do
    first = lease(f)
    second = lease(f)
    parent = self()

    holder =
      Task.async(fn ->
        Admission.with_lease(first, fn _, _ ->
          send(parent, :held)

          receive do
            :release -> :released
          after
            5_000 -> :fixture_timeout
          end
        end)
      end)

    assert_receive :held
    other = Task.async(fn -> AgentRuntime.emit(second, "status", %{"status" => "running"}) end)
    result = Task.yield(other, 1_000)
    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder)
    if is_nil(result), do: Task.await(other)
    assert {:ok, {:ok, event}} = result
    assert event.run_id == second.run_id
    assert Repo.aggregate(from(e in RunEvent, where: e.run_id == ^second.run_id), :count) == 1
  end

  test "a lease expiring while its row lock is queued cannot publish a late event", f do
    lease = lease(f)
    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          Repo.one!(from(r in Run, where: r.id == ^lease.run_id, lock: "FOR UPDATE"), log: false)
          send(parent, :held)

          receive do
            :expire ->
              expiry = DateTime.add(DateTime.utc_now(), 200, :millisecond)

              Repo.update_all(from(r in Run, where: r.id == ^lease.run_id),
                set: [lease_until: expiry]
              )

              send(parent, {:expiry, expiry})

              receive do
                :commit -> :expired
              after
                5_000 -> raise "fixture_timeout"
              end
          after
            5_000 -> raise "fixture_timeout"
          end
        end)
      end)

    assert_receive :held

    waiter =
      Task.async(fn ->
        Repo.checkout(fn ->
          %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)
          send(parent, {:waiter, backend})
          AgentRuntime.emit(lease, "status", %{"status" => "late"})
        end)
      end)

    assert_receive {:waiter, backend}

    ClusterCase.await!(
      fn ->
        %{rows: [[waiting]]} =
          Repo.query!(
            "SELECT wait_event_type = 'Lock' FROM pg_stat_activity WHERE pid = $1",
            [backend],
            log: false
          )

        waiting == true
      end,
      2_000
    )

    send(holder.pid, :expire)
    assert_receive {:expiry, expiry}

    ClusterCase.await!(
      fn ->
        %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
        DateTime.compare(now, expiry) == :gt
      end,
      2_000
    )

    send(holder.pid, :commit)
    assert {:ok, :expired} = Task.await(holder)
    assert {:error, :stale_execution} = Task.await(waiter)
    assert Repo.aggregate(from(e in RunEvent, where: e.run_id == ^lease.run_id), :count) == 0
    assert Repo.get!(Run, lease.run_id).provider_calls == 0
  end

  test "a lease expiring behind a turn lock cannot publish", f do
    run = CapacityFixtures.storefront(f)
    {:ok, lease} = Admission.claim(f.owner, run.id)
    expiry = DateTime.add(DateTime.utc_now(), 1_000, :millisecond)
    Repo.update_all(from(r in Run, where: r.id == ^run.id), set: [lease_until: expiry])

    assert {:error, :stale_execution} =
             behind_lock(
               AgenticAssistantPlatformVe.Chat.Turn,
               run.chat_turn_id,
               expiry,
               fn -> AgentRuntime.emit(lease, "status", %{"status" => "late"}) end
             )

    assert Repo.aggregate(from(e in RunEvent, where: e.run_id == ^run.id), :count) == 0
  end

  test "a chat session expiring behind a turn lock cannot publish", f do
    run = CapacityFixtures.storefront(f)
    {:ok, lease} = Admission.claim(f.owner, run.id)
    # Session timestamps store whole seconds; leave a real future lock window.
    expiry = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.add(2, :second)

    Repo.update_all(
      from(s in AgenticAssistantPlatformVe.Chat.Session, where: s.id == ^run.chat_session_id),
      set: [expires_at: expiry]
    )

    assert {:error, :scope_unavailable} =
             behind_lock(
               AgenticAssistantPlatformVe.Chat.Turn,
               run.chat_turn_id,
               expiry,
               fn -> AgentRuntime.emit(lease, "status", %{"status" => "late"}) end
             )

    assert Repo.aggregate(from(e in RunEvent, where: e.run_id == ^run.id), :count) == 0
  end

  test "a lease expiring behind provider configuration cannot send its prepared request", f do
    lease = lease(f)
    {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
    expiry = DateTime.add(DateTime.utc_now(), 1_000, :millisecond)
    Repo.update_all(from(r in Run, where: r.id == ^lease.run_id), set: [lease_until: expiry])

    assert {:error, :stale_execution} =
             behind_lock(
               AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderConnection,
               permit.connection_id,
               expiry,
               fn -> Router.start(permit, lease, "synthetic expired send") end
             )

    assert Repo.get!(Dispatch, permit.id).status == "prepared"
    assert Repo.get!(Run, lease.run_id).provider_calls == 0
  end

  test "a native grant expiring behind its integration lock cannot publish", f do
    admin = AgentRuntime.AdminFixtures.enqueue(f.owner)
    {:ok, lease} = Admission.claim(f.owner, admin.run.id)
    expiry = DateTime.add(DateTime.utc_now(), 1_000, :millisecond)

    Repo.update_all(from(s in AgentRuntime.Admin.StaffSession, where: s.id == ^admin.session.id),
      set: [grant_expires_at: expiry]
    )

    assert {:error, :admin_authorization_required} =
             behind_lock(
               AgentRuntime.Admin.Integration,
               admin.integration.id,
               expiry,
               fn -> AgentRuntime.emit(lease, "status", %{"status" => "late"}) end
             )

    assert Repo.aggregate(from(e in RunEvent, where: e.run_id == ^admin.run.id), :count) == 0
  end

  test "an OAuth connection expiring behind its row lock cannot send", f do
    lease = lease(f)

    connection =
      Repo.get_by!(AgentRuntime.Inference.ProviderConnection, tenant_id: f.scope.tenant_id)

    expiry = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.add(2, :second)

    connection
    |> Ecto.Changeset.change(
      auth_mode: "oauth",
      expires_at: expiry,
      encrypted_credentials: Jason.encode!(%{"access_token" => "SYNTHETIC-CAPACITY-OAUTH"})
    )
    |> Repo.update!(log: false)

    {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})

    assert {:error, :provider_unverified} =
             behind_lock(
               AgentRuntime.Inference.ProviderConnection,
               connection.id,
               expiry,
               fn -> Router.start(permit, lease, "synthetic expired OAuth send") end
             )

    assert Repo.get!(Dispatch, permit.id).status == "prepared"
    assert Repo.get!(Run, lease.run_id).provider_calls == 0
  end

  defp behind_lock(schema, id, expiry, action) do
    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          Repo.one!(from(row in schema, where: row.id == ^id, lock: "FOR UPDATE"), log: false)
          send(parent, :held)

          receive do
            :release -> :released
          after
            5_000 -> raise "fixture_timeout"
          end
        end)
      end)

    assert_receive :held

    waiter =
      Task.async(fn ->
        Repo.checkout(fn ->
          %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)
          send(parent, {:waiter, backend})
          action.()
        end)
      end)

    assert_receive {:waiter, backend}

    ClusterCase.await!(
      fn ->
        %{rows: [[waiting]]} =
          Repo.query!(
            "SELECT wait_event_type = 'Lock' FROM pg_stat_activity WHERE pid = $1",
            [backend],
            log: false
          )

        waiting == true
      end,
      2_000
    )

    ClusterCase.await!(
      fn ->
        %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)
        DateTime.compare(now, expiry) == :gt
      end,
      2_000
    )

    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder)
    Task.await(waiter)
  end

  defp lease(f) do
    session = AgenticAssistantPlatformVe.ChatFixtures.chat_session_fixture(f.scope)

    {:ok, run} =
      AgentRuntime.enqueue(f.owner, %{profile: "storefront", chat_session_id: session.id})

    {:ok, lease} = Admission.claim(f.owner, run.id)
    lease
  end
end
