defmodule AgenticAssistantPlatformVe.Assistant.AuditCleanupConcurrencyTest do
  use ExUnit.Case, async: false
  import Ecto.Query
  import AgenticAssistantPlatformVe.TenantsFixtures
  import AgenticAssistantPlatformVe.ProviderTransportFixture
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Assistant.{Audit, ExecutionGuard, RunRequest}
  alias AgenticAssistantPlatformVe.Providers.{Admission, Model}
  alias BeamWeaver.Core.Message
  alias Ecto.Adapters.SQL.Sandbox

  setup do
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
    :ok
  end

  test "locked accounting cannot postpone transport cleanup or admission release" do
    alias Ecto.Adapters.SQL.Sandbox
    alias AgenticAssistantPlatformVe.Assistant.{Audit, RunRequest}
    alias AgenticAssistantPlatformVe.Tenants.Tenant
    owner = self()

    admission =
      start_supervised!({Admission, name: nil, global_limit: 1, per_tenant_limit: 1},
        id: :cleanup_admission
      )

    Sandbox.unboxed_run(Repo, fn ->
      scope = scope_fixture()

      model = %Model{
        tenant_id: scope.tenant_id,
        connection_id: Ecto.UUID.generate(),
        provider: :openai,
        model: "fixture"
      }

      {:ok, run} =
        Audit.start(scope, %{
          session_public_id: "chat_sess_cleanup",
          turn_public_id: "chat_turn_cleanup",
          attempt: 1,
          config_hash: String.duplicate("c", 64)
        })

      {:ok, guard} = ExecutionGuard.open(scope, [model], audit_run: run, admission: admission)
      {guard_pid, _} = guard
      Sandbox.allow(Repo, self(), guard_pid)
      {:ok, opts} = ExecutionGuard.options(guard, model)
      assert :ok = opts[:before_wire].()
      assert :ok = opts[:register_cancel].(fn -> send(owner, :transport_closed) end)
      [request] = Repo.all(from(r in RunRequest, where: r.run_id == ^run.id))

      locker =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            Repo.transaction(fn ->
              Repo.one!(from(r in RunRequest, where: r.id == ^request.id, lock: "FOR UPDATE"))
              send(owner, {:accounting_locked, self()})

              receive do
                :release -> :ok
              after
                3_000 -> flunk("accounting barrier not released")
              end
            end)
          end)
        end)

      assert_receive {:accounting_locked, locker_pid}, 2_000
      cancelling = Task.async(fn -> ExecutionGuard.cancel(guard) end)

      try do
        assert_receive :transport_closed, 300
        assert {:ok, permit} = Admission.acquire(scope, name: admission)
        Admission.release(permit, name: admission)
        assert :ok = Task.await(cancelling, 300)
      after
        send(locker_pid, :release)
        Task.await(locker, 5_000)
        if Process.alive?(cancelling.pid), do: Task.await(cancelling, 5_000)
        ExecutionGuard.close(guard)
        await_cleanup()
        Repo.delete_all(from(t in Tenant, where: t.id == ^scope.tenant_id))
      end
    end)
  end

  test "consumer halt closes the wire and releases admission before waiting on locked accounting" do
    alias Ecto.Adapters.SQL.Sandbox
    alias AgenticAssistantPlatformVe.Providers.Admission
    alias AgenticAssistantPlatformVe.Tenants.Tenant
    owner = self()
    admission = start_supervised!({Admission, name: nil, global_limit: 1, per_tenant_limit: 1})
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      Process.flag(:trap_exit, true)

      conn =
        conn
        |> Plug.Conn.put_resp_content_type("text/event-stream")
        |> Plug.Conn.send_chunked(200)

      {:ok, conn} =
        Plug.Conn.chunk(conn, "data: " <> Jason.encode!(frame(%{"content" => "Ho"})) <> "\n\n")

      send(owner, {:halt_http, self()})

      receive do
        :release_http -> conn
        {:EXIT, _, :shutdown} -> conn
      after
        5_000 -> flunk("HTTP barrier not released")
      end
    end)

    Sandbox.unboxed_run(Repo, fn ->
      scope = scope_fixture()

      model = %Model{
        tenant_id: scope.tenant_id,
        connection_id: Ecto.UUID.generate(),
        provider: :openai,
        model: "gpt-4.1-mini"
      }

      {:ok, run} =
        Audit.start(scope, %{
          session_public_id: "chat_sess_halt",
          turn_public_id: "chat_turn_halt",
          attempt: 1,
          config_hash: String.duplicate("d", 64)
        })

      resolver = fn _ ->
        {:ok,
         %{
           id: model.connection_id,
           tenant_id: scope.tenant_id,
           provider: :openai,
           auth_mode: :api_key,
           api_key: "synthetic-secret",
           base_url: "http://localhost:#{bypass.port}/v1"
         }}
      end

      {:ok, guard} =
        ExecutionGuard.open(scope, [model],
          audit_run: run,
          resolve_connection: resolver,
          admission: admission
        )

      {guard_pid, _} = guard
      Sandbox.allow(Repo, self(), guard_pid)
      {:ok, opts} = ExecutionGuard.options(guard, model)

      opts =
        Keyword.put(opts, :on_text, fn ->
          send(owner, {:text_ready, self()})

          receive do
            :continue -> :ok
          after
            3_000 -> flunk("text barrier was not released")
          end
        end)

      consumer =
        Task.async(fn ->
          {:ok, stream} = Model.stream_typed_events(model, [Message.user("Synthetic")], opts)
          result = Enum.take(stream, 1)
          send(owner, :consumer_completed)
          result
        end)

      assert_receive {:halt_http, http_pid}, 3_000
      assert_receive {:text_ready, consumer_pid}, 3_000
      [request] = requests(run)

      locker =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            Repo.transaction(fn ->
              Repo.one!(from(r in RunRequest, where: r.id == ^request.id, lock: "FOR UPDATE"))
              send(owner, {:halt_locked, self()})

              receive do
                :release -> :ok
              after
                3_000 -> flunk("halt barrier was not released")
              end
            end)
          end)
        end)

      assert_receive {:halt_locked, locker_pid}, 2_000
      send(consumer_pid, :continue)

      try do
        assert {:ok, permit} = acquire_until(scope, admission, 20)
        Admission.release(permit, name: admission)
      after
        send(locker_pid, :release)
        Task.await(locker, 5_000)
        Task.await(consumer, 5_000)
        assert_receive :consumer_completed
        send(http_pid, :release_http)
        ExecutionGuard.close(guard)
        await_cleanup()
        Repo.delete_all(from(t in Tenant, where: t.id == ^scope.tenant_id))
      end
    end)
  end

  test "cancellation or tenant suspension wins while native engine completion waits on its run row" do
    alias AgenticAssistantPlatformVe.{Assistant, Providers, Tenants}
    alias AgenticAssistantPlatformVe.Assistant.Run
    owner = self()

    Sandbox.unboxed_run(Repo, fn ->
      for action <- [:cancel, :suspend] do
        scope = scope_fixture()

        {:ok, _} =
          Providers.connect(
            scope,
            %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"},
            %{"api_key" => "synthetic-secret"}
          )

        bypass = Bypass.open()

        Bypass.expect_once(bypass, fn conn ->
          sse(conn, [frame(%{"content" => "Hola "}), frame(%{}, "stop")])
        end)

        resolver = fn model ->
          {:ok,
           %{
             id: model.connection_id,
             tenant_id: model.tenant_id,
             provider: model.provider,
             auth_mode: :api_key,
             api_key: "synthetic-secret",
             base_url: "http://localhost:#{bypass.port}/v1"
           }}
        end

        snapshot = %{
          tenant_id: scope.tenant_id,
          session_public_id: "chat_sess_finish",
          turn_public_id: "chat_turn_finish",
          attempt: 1,
          version: 1,
          last_sequence: 1,
          messages: [%{sequence: 1, role: "user", content_redacted: "Synthetic question"}]
        }

        consumer =
          Task.async(fn ->
            Sandbox.unboxed_run(Repo, fn ->
              Assistant.run(scope, snapshot,
                resolve_connection: resolver,
                on_guard: fn guard -> send(owner, {:finish_guard, guard}) end,
                on_event: fn _ ->
                  send(owner, {:finish_text, self()})

                  receive do
                    :continue -> :ok
                  after
                    3_000 -> flunk("finish text barrier not released")
                  end
                end
              )
            end)
          end)

        try do
          assert_receive {:finish_guard, guard}, 3_000

          assert_receive {:finish_text, consumer_pid}, 10_000

          run = Repo.one!(from r in Run, where: r.tenant_id == ^scope.tenant_id)

          locker =
            Task.async(fn ->
              Sandbox.unboxed_run(Repo, fn ->
                Repo.transaction(fn ->
                  Repo.one!(from r in Run, where: r.id == ^run.id, lock: "FOR UPDATE")
                  send(owner, {:finish_locked, self()})

                  receive do
                    :release -> :ok
                  after
                    4_000 -> flunk("finish lock not released")
                  end
                end)
              end)
            end)

          assert_receive {:finish_locked, locker_pid}, 2_000

          try do
            send(consumer_pid, :continue)
            assert finish_waiting?(50)

            expected =
              if action == :cancel do
                assert :ok = ExecutionGuard.cancel(guard)
                :cancelled
              else
                {:ok, _} =
                  Tenants.update_tenant(Tenants.get_tenant!(scope.tenant_id), %{
                    status: "suspended"
                  })

                :tenant_inactive
              end

            send(locker_pid, :release)
            Task.await(locker, 5_000)
            assert {:error, ^expected} = Task.await(consumer, 5_000)
            refute Repo.get!(Run, run.id).status == "completed"
          after
            send(locker_pid, :release)
            if Process.alive?(locker.pid), do: Task.await(locker, 5_000)
            if Process.alive?(consumer.pid), do: Task.await(consumer, 5_000)
            ExecutionGuard.close(guard)
            await_cleanup()
          end
        after
          Task.shutdown(consumer, :brutal_kill)
          await_cleanup()
          Repo.delete_all(from t in Tenants.Tenant, where: t.id == ^scope.tenant_id)
        end
      end
    end)
  end

  defp finish_waiting?(0), do: false

  defp finish_waiting?(tries) do
    %{rows: [[waiting]]} =
      Repo.query!(
        "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock' AND query LIKE '%assistant_runs%' AND cardinality(pg_blocking_pids(pid)) > 0)",
        [],
        log: false
      )

    if waiting,
      do: true,
      else:
        (
          Process.sleep(10)
          finish_waiting?(tries - 1)
        )
  end

  defp acquire_until(scope, admission, tries) do
    case AgenticAssistantPlatformVe.Providers.Admission.acquire(scope, name: admission) do
      {:error, :capacity_limited} when tries > 0 ->
        Process.sleep(10)
        acquire_until(scope, admission, tries - 1)

      other ->
        other
    end
  end

  defp requests(run), do: Repo.all(from(r in RunRequest, where: r.run_id == ^run.id))

  defp await_cleanup do
    for pid <- Task.Supervisor.children(AgenticAssistantPlatformVe.Assistant.CleanupSupervisor) do
      ref = Process.monitor(pid)

      receive do
        {:DOWN, ^ref, :process, ^pid, _} -> :ok
      after
        5_000 -> flunk("bounded accounting cleanup did not stop")
      end
    end
  end
end
