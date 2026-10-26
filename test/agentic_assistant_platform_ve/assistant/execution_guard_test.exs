defmodule AgenticAssistantPlatformVe.Assistant.ExecutionGuardTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.Assistant.ExecutionGuard
  alias AgenticAssistantPlatformVe.Providers.{Admission, Model}
  alias AgenticAssistantPlatformVe.Tenants

  setup do
    scope = scope_fixture()

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: "primary",
      provider: :openai,
      model: "fixture"
    }

    admission = start_supervised!({Admission, name: nil, global_limit: 1, per_tenant_limit: 1})
    {:ok, guard} = ExecutionGuard.open(scope, [model], admission: admission)
    on_exit(fn -> ExecutionGuard.close(guard) end)
    %{scope: scope, model: model, guard: guard, admission: admission}
  end

  test "trusted durable attempt checks deny every purpose before allocation or dispatch", ctx do
    gate = :atomics.new(1, [])

    checker = fn ->
      if :atomics.get(gate, 1) == 0, do: :ok, else: {:error, :cancelled}
    end

    {:ok, guard} =
      ExecutionGuard.open(ctx.scope, [ctx.model],
        admission: ctx.admission,
        execution_check: checker
      )

    on_exit(fn -> ExecutionGuard.close(guard) end)
    {:ok, opts} = ExecutionGuard.options(guard, ctx.model, purpose: :summary)
    :atomics.put(gate, 1, 1)
    assert ExecutionGuard.check(guard) == {:error, :cancelled}
    assert ExecutionGuard.authorize_scope(guard, ctx.scope) == {:error, :cancelled}
    assert ExecutionGuard.options(guard, ctx.model) == {:error, :cancelled}
    assert opts[:before_wire].() == {:error, :cancelled}
    assert ExecutionGuard.snapshot(guard).dispatched == 0
  end

  test "a waiting durable check cannot block transport cancellation", ctx do
    parent = self()

    checker = fn ->
      send(parent, {:durable_check_waiting, self()})

      receive do
        :release_durable_check -> :ok
      after
        2_000 -> {:error, :event_unavailable}
      end
    end

    {:ok, guard} = ExecutionGuard.open(ctx.scope, [ctx.model], execution_check: checker)
    on_exit(fn -> ExecutionGuard.close(guard) end)
    task = Task.async(fn -> ExecutionGuard.check(guard) end)
    assert_receive {:durable_check_waiting, checker_pid}, 1_000
    assert :ok = ExecutionGuard.cancel(guard)
    send(checker_pid, :release_durable_check)
    assert Task.await(task) == {:error, :cancelled}
  end

  test "concurrent evidence callers receive their own effective batch atomically", ctx do
    alias AgenticAssistantPlatformVe.Catalog.ProductDocument

    products =
      for id <- 1..2,
          do: %ProductDocument{id: id, tenant_id: ctx.scope.tenant_id, catalog_status: "active"}

    assert {:ok, _} = ExecutionGuard.register_products(ctx.guard, products)

    replies =
      Task.async_stream(
        1..5,
        fn n ->
          reference = "p_#{rem(n, 2) + 1}"

          result =
            ExecutionGuard.record_evidence(ctx.guard, [
              %{
                "reference" => reference,
                "price" => Integer.to_string(n),
                "facts_source" => "catalog"
              }
            ])

          {n, reference, result}
        end,
        max_concurrency: 5
      )
      |> Enum.to_list()

    for {:ok, {n, reference, reply}} <- replies do
      assert {:ok, [%{"reference" => ^reference, "price" => price}]} = reply
      assert price == Integer.to_string(n)
    end
  end

  test "a tagged accounting failure stays accounting failure before the next stream pull", ctx do
    {:ok, opts} = ExecutionGuard.options(ctx.guard, ctx.model)
    {pid, token} = ctx.guard
    send(pid, {token, :accounting_failed})
    assert ExecutionGuard.check(ctx.guard) == {:error, :accounting_unavailable}

    {:ok, stream} =
      AgenticAssistantPlatformVe.Providers.Model.stream_typed_events(
        ctx.model,
        [BeamWeaver.Core.Message.user("Synthetic")],
        opts
      )

    events = Enum.map(stream, & &1.event)

    assert [
             %BeamWeaver.Stream.Events.Error{
               error: %BeamWeaver.Core.Error{type: :accounting_unavailable}
             }
           ] = events
  end

  test "all request purposes share eight actual dispatches and release capacity", ctx do
    for _purpose <- [:summary, :answer, :fallback, :answer, :answer, :answer, :answer, :answer] do
      assert {:ok, opts} = ExecutionGuard.options(ctx.guard, ctx.model)
      assert :ok = opts[:before_wire].()
      assert {:error, :capacity_limited} = Admission.acquire(ctx.scope, name: ctx.admission)
      assert :ok = opts[:after_request].()
      assert :ok = opts[:after_request].()
    end

    assert {:error, :request_limit} = ExecutionGuard.options(ctx.guard, ctx.model)
    assert ExecutionGuard.snapshot(ctx.guard).dispatched == 8
    assert {:ok, permit} = Admission.acquire(ctx.scope, name: ctx.admission)
    :ok = Admission.release(permit, name: ctx.admission)
  end

  test "one request cannot be sent again and an exhausted node does not count a dispatch", ctx do
    {:ok, opts} = ExecutionGuard.options(ctx.guard, ctx.model)
    {:ok, permit} = Admission.acquire(ctx.scope, name: ctx.admission)
    assert {:error, :capacity_limited} = opts[:before_wire].()
    assert ExecutionGuard.snapshot(ctx.guard).dispatched == 0
    :ok = Admission.release(permit, name: ctx.admission)
    assert :ok = opts[:before_wire].()
    assert {:error, :request_already_sent} = opts[:before_wire].()
    :ok = opts[:after_request].()
  end

  test "fresh tenant status and model identity are checked before dispatch", ctx do
    assert {:error, :forbidden} =
             ExecutionGuard.options(ctx.guard, %{ctx.model | tenant_id: ctx.scope.tenant_id + 1})

    {:ok, opts} = ExecutionGuard.options(ctx.guard, ctx.model)
    tenant = Tenants.get_tenant!(ctx.scope.tenant_id)
    {:ok, _} = Tenants.disable_tenant(tenant)
    assert {:error, :tenant_inactive} = opts[:before_wire].()
    assert ExecutionGuard.snapshot(ctx.guard).dispatched == 0
  end

  test "cancel closes active transport, releases admission and prevents fallback", ctx do
    parent = self()
    {:ok, opts} = ExecutionGuard.options(ctx.guard, ctx.model)
    :ok = opts[:before_wire].()
    :ok = opts[:register_cancel].(fn -> send(parent, :closed_transport) end)
    :ok = ExecutionGuard.cancel(ctx.guard)
    assert_receive :closed_transport
    assert opts[:cancelled?].()
    refute ExecutionGuard.allow_fallback?(ctx.guard, :provider_unavailable)
    assert {:error, :cancelled} = ExecutionGuard.options(ctx.guard, ctx.model)
    assert {:ok, permit} = Admission.acquire(ctx.scope, name: ctx.admission)
    :ok = Admission.release(permit, name: ctx.admission)
  end

  test "fallback happens at most once before any public text and only for provider failures",
       ctx do
    models = [ctx.model, %{ctx.model | connection_id: "fallback", provider: :openrouter}]
    {:ok, enabled} = ExecutionGuard.open(ctx.scope, models, admission: ctx.admission)
    on_exit(fn -> ExecutionGuard.close(enabled) end)
    refute ExecutionGuard.allow_fallback?(enabled, :forbidden)
    refute ExecutionGuard.allow_fallback?(enabled, :provider_authentication_failed)
    assert ExecutionGuard.allow_fallback?(enabled, :rate_limited)
    refute ExecutionGuard.allow_fallback?(enabled, :provider_unavailable)
    {:ok, other} = ExecutionGuard.open(ctx.scope, models, admission: ctx.admission)
    on_exit(fn -> ExecutionGuard.close(other) end)
    :ok = ExecutionGuard.public_text(other)
    refute ExecutionGuard.allow_fallback?(other, :provider_timeout)
  end

  test "a dead wire owner releases a permit while a conversation remains alive", ctx do
    parent = self()
    {:ok, opts} = ExecutionGuard.options(ctx.guard, ctx.model)

    {pid, monitor} =
      spawn_monitor(fn ->
        :ok = opts[:before_wire].()
        send(parent, :sent)

        receive do
          :stop -> :ok
        end
      end)

    assert_receive :sent
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}

    assert eventually(fn ->
             case Admission.acquire(ctx.scope, name: ctx.admission) do
               {:ok, permit} ->
                 Admission.release(permit, name: ctx.admission)
                 true

               _ ->
                 false
             end
           end)
  end

  test "owner crash closes a separately supervised live wire", ctx do
    parent = self()

    {owner, owner_monitor} =
      spawn_monitor(fn ->
        {:ok, handle} = ExecutionGuard.open(ctx.scope, [ctx.model], admission: ctx.admission)
        {:ok, opts} = ExecutionGuard.options(handle, ctx.model)
        send(parent, {:guard_ready, handle, opts})

        receive do
          :stop -> :ok
        end
      end)

    assert_receive {:guard_ready, {guard_pid, _} = handle, opts}
    guard_monitor = Process.monitor(guard_pid)

    wire =
      spawn(fn ->
        :ok = opts[:before_wire].()
        :ok = opts[:register_cancel].(fn -> send(parent, :owner_crash_closed) end)
        send(parent, :wire_ready)

        receive do
          :stop -> :ok
        end
      end)

    on_exit(fn ->
      Process.exit(wire, :kill)
      ExecutionGuard.close(handle)
    end)

    assert_receive :wire_ready
    Process.exit(owner, :kill)
    assert_receive {:DOWN, ^owner_monitor, :process, ^owner, :killed}
    assert_receive {:DOWN, ^guard_monitor, :process, ^guard_pid, _}
    assert_receive :owner_crash_closed
    assert {:ok, permit} = Admission.acquire(ctx.scope, name: ctx.admission)
    :ok = Admission.release(permit, name: ctx.admission)
  end

  test "completed HTTP wire retains closer until buffered consumer closes", ctx do
    parent = self()
    {:ok, opts} = ExecutionGuard.options(ctx.guard, ctx.model)

    {pid, monitor} =
      spawn_monitor(fn ->
        :ok = opts[:before_wire].()
        :ok = opts[:register_cancel].(fn -> send(parent, :buffer_closed) end)
      end)

    assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}

    assert eventually(fn ->
             case Admission.acquire(ctx.scope, name: ctx.admission) do
               {:ok, permit} ->
                 Admission.release(permit, name: ctx.admission)
                 true

               _ ->
                 false
             end
           end)

    :ok = ExecutionGuard.cancel(ctx.guard)
    assert_receive :buffer_closed
  end

  test "a wrong capability cannot close another execution guard", ctx do
    {pid, _token} = ctx.guard
    assert {:error, :forbidden} = ExecutionGuard.close({pid, make_ref()})
    assert :ok = ExecutionGuard.check(ctx.guard)
  end

  test "four tool rounds share a turn budget independently of request count", ctx do
    for _ <- 1..4, do: assert(:ok == ExecutionGuard.tool_round(ctx.guard))
    assert {:error, :tool_round_limit} = ExecutionGuard.tool_round(ctx.guard)
    assert ExecutionGuard.snapshot(ctx.guard).tool_rounds == 4
    assert ExecutionGuard.snapshot(ctx.guard).dispatched == 0
  end

  test "an absent enabled fallback cannot activate another provider", ctx do
    refute ExecutionGuard.allow_fallback?(ctx.guard, :provider_unavailable)
  end

  test "cancellation cleanup survives a killed cancellation caller", ctx do
    parent = self()

    admission =
      start_supervised!(
        Supervisor.child_spec({Admission, name: nil, global_limit: 2, per_tenant_limit: 2},
          id: :cancel_admission
        )
      )

    {:ok, handle} = ExecutionGuard.open(ctx.scope, [ctx.model], admission: admission)
    on_exit(fn -> ExecutionGuard.close(handle) end)

    for _ <- 1..2 do
      {:ok, opts} = ExecutionGuard.options(handle, ctx.model)
      :ok = opts[:before_wire].()

      :ok =
        opts[:register_cancel].(fn ->
          send(parent, {:closing, self()})

          receive do
            :continue_cleanup -> :ok
          after
            1_000 -> :ok
          end

          send(parent, :closed_one)
        end)
    end

    {caller, monitor} = spawn_monitor(fn -> ExecutionGuard.cancel(handle) end)
    assert_receive {:closing, closer}
    Process.exit(caller, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^caller, :killed}
    send(closer, :continue_cleanup)
    assert_receive :closed_one
    assert_receive {:closing, second}
    send(second, :continue_cleanup)
    assert_receive :closed_one
    assert {:error, :cancelled} = ExecutionGuard.check(handle)
    assert {:ok, permit} = Admission.acquire(ctx.scope, name: admission)
    :ok = Admission.release(permit, name: admission)
  end

  defp eventually(fun),
    do:
      Enum.reduce_while(1..50, false, fn _, _ ->
        if fun.(),
          do: {:halt, true},
          else:
            (
              Process.sleep(5)
              {:cont, false}
            )
      end)
end
