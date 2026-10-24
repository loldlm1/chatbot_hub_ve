defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionsRaceTest do
  use ExUnit.Case, async: false
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Accounts, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Accounts.UserToken
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections
  alias Ecto.Adapters.SQL.Sandbox

  setup do
    fixture =
      unboxed(fn ->
        owner = AgenticAssistantPlatformVe.AccountsFixtures.operator_fixture()
        token = Accounts.generate_user_session_token(owner)
        tenant = AgenticAssistantPlatformVe.TenantsFixtures.tenant_fixture()
        {:ok, ref} = Connections.owner_session(token)

        {:ok, auth} =
          Connections.begin_oauth(
            ref,
            {:tenant, tenant.id},
            "http://127.0.0.1:1455/auth/callback"
          )

        state = URI.decode_query(URI.parse(auth.authorize_url).query)["state"]
        %{owner: owner, token: token, tenant: tenant, ref: ref, state: state}
      end)

    on_exit(fn ->
      unboxed(fn ->
        Repo.delete_all(
          from t in AgenticAssistantPlatformVe.Tenants.Tenant, where: t.id == ^fixture.tenant.id
        )

        Repo.delete_all(
          from u in AgenticAssistantPlatformVe.Accounts.User, where: u.id == ^fixture.owner.id
        )
      end)
    end)

    fixture
  end

  test "callback consumption and concurrent logout cannot invert session and attempt locks",
       fixture do
    parent = self()

    handler =
      attach_barrier(parent, fn sql ->
        String.contains?(sql, "FROM \"agent_oauth_attempts\"") and
          String.contains?(sql, "FOR UPDATE")
      end)

    on_exit(fn -> :telemetry.detach(handler) end)

    claim =
      Task.async(fn ->
        unboxed(fn ->
          Process.put(:provider_race_barrier, true)

          Connections.claim_oauth_callback(%{
            "state" => fixture.state,
            "code" => "SYNTHETIC",
            "client_id" => "oaiapp_test"
          })
        end)
      end)

    assert_receive {:query_barrier, claimant}, 5_000

    logout =
      Task.async(fn ->
        unboxed(fn ->
          Repo.transaction(fn ->
            [[pid]] = Repo.query!("SELECT pg_backend_pid()", [], log: false).rows
            send(parent, {:second_backend, pid})

            Repo.delete_all(from(s in UserToken, where: s.id == ^fixture.ref.session_id),
              log: false
            )
          end)
        end)
      end)

    assert_receive {:second_backend, pid}, 5_000
    assert wait_for_block(pid)
    send(claimant, :release_query)
    assert {:ok, _claim} = Task.await(claim, 5_000)
    assert {:ok, {1, nil}} = Task.await(logout, 5_000)
  end

  test "scope disable serializes behind a connection mutation that already admitted that scope",
       fixture do
    parent = self()
    handler = attach_barrier(parent, &String.contains?(&1, "FROM \"tenants\""))
    on_exit(fn -> :telemetry.detach(handler) end)

    mutation =
      Task.async(fn ->
        unboxed(fn ->
          Process.put(:provider_race_barrier, true)
          Connections.put_api_key(fixture.ref, {:tenant, fixture.tenant.id}, :openai, "SYNTHETIC")
        end)
      end)

    assert_receive {:query_barrier, mutator}, 5_000

    disable =
      Task.async(fn ->
        unboxed(fn ->
          Repo.transaction(fn ->
            [[pid]] = Repo.query!("SELECT pg_backend_pid()", [], log: false).rows
            send(parent, {:second_backend, pid})
            Tenants.update_tenant(fixture.tenant, %{status: "disabled"})
          end)
        end)
      end)

    assert_receive {:second_backend, pid}, 5_000
    blocked = wait_for_block(pid)
    send(mutator, :release_query)
    assert blocked
    assert {:ok, _connection} = Task.await(mutation, 5_000)
    assert {:ok, {:ok, _tenant}} = Task.await(disable, 5_000)

    assert {:error, :provider_unavailable} =
             unboxed(fn -> Connections.resolve({:tenant, fixture.tenant.id}, :openai) end)
  end

  for phase <- [:claim, :adoption] do
    test "refresh #{phase} rechecks session expiry after a connection lock wait", f do
      alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ProviderConnection, TokenGrant}
      parent = self()

      {c, claim, expiry} =
        unboxed(fn ->
          {:ok, public} =
            Connections.put_api_key(f.ref, {:tenant, f.tenant.id}, :openai, "SYNTHETIC")

          c =
            Repo.get!(ProviderConnection, public.id)
            |> Ecto.Changeset.change(
              auth_mode: "oauth",
              encrypted_credentials: Jason.encode!(%{"refresh_token" => "SYNTHETIC"})
            )
            |> Repo.update!()

          claim =
            if unquote(phase) == :adoption do
              {:ok, claim} =
                Connections.claim_refresh(f.ref, {:tenant, f.tenant.id}, c.id, c.auth_version)

              claim
            end

          expiry = DateTime.add(DateTime.utc_now(:second), 2)

          Repo.update_all(from(t in UserToken, where: t.id == ^f.ref.session_id),
            set: [expires_at: expiry]
          )

          {c, claim, expiry}
        end)

      holder =
        Task.async(fn ->
          unboxed(fn ->
            Repo.transaction(fn ->
              Repo.one!(from(c in ProviderConnection, where: c.id == ^c.id, lock: "FOR UPDATE"),
                log: false
              )

              send(parent, {:holding_refresh_row, self()})

              receive do
                :release_refresh_row -> :ok
              after
                5_000 -> raise "refresh lock timed out"
              end
            end)
          end)
        end)

      assert_receive {:holding_refresh_row, holding}, 5_000

      waiting =
        Task.async(fn ->
          unboxed(fn ->
            [[pid]] = Repo.query!("SELECT pg_backend_pid()", [], log: false).rows
            send(parent, {:refresh_backend, pid})

            if unquote(phase) == :claim do
              Connections.claim_refresh(f.ref, {:tenant, f.tenant.id}, c.id, c.auth_version)
            else
              grant = %TokenGrant{
                credentials: %{"access_token" => "NEVER-ADOPT"},
                expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
              }

              Connections.finish_refresh(claim, {:ok, grant})
            end
          end)
        end)

      assert_receive {:refresh_backend, pid}, 5_000
      blocked = wait_for_block(pid)
      wait_until_expired(expiry)
      send(holding, :release_refresh_row)
      assert blocked
      assert {:ok, :ok} = Task.await(holder, 5_000)
      assert {:error, :unauthorized} = Task.await(waiting, 5_000)
      stored = unboxed(fn -> Repo.reload!(c) end)
      assert stored.auth_version == c.auth_version
      refute stored.encrypted_credentials =~ "NEVER-ADOPT"
    end
  end

  for expiry_kind <- [:session, :lease] do
    test "refresh adoption rechecks #{expiry_kind} expiry after a job metadata lock wait", f do
      alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ProviderConnection, TokenGrant}
      alias AgenticAssistantPlatformVe.Workers.ProviderRefreshWorker
      parent = self()

      {c, job, claim, expiry} =
        unboxed(fn ->
          scope = {:tenant, f.tenant.id}
          {:ok, public} = Connections.put_api_key(f.ref, scope, :openai, "SYNTHETIC")

          c =
            Repo.get!(ProviderConnection, public.id)
            |> Ecto.Changeset.change(
              auth_mode: "oauth",
              encrypted_credentials: Jason.encode!(%{"refresh_token" => "SYNTHETIC"})
            )
            |> Repo.update!()

          {:ok, job} = ProviderRefreshWorker.enqueue(f.ref, scope, c.id, c.auth_version)
          job = Repo.update!(Ecto.Changeset.change(job, state: "executing"))
          {:ok, claim} = Connections.claim_refresh(f.ref, scope, c.id, c.auth_version)

          expiry =
            if unquote(expiry_kind) == :session,
              do: DateTime.add(DateTime.utc_now(:second), 2),
              else: DateTime.add(DateTime.utc_now(), 2)

          if unquote(expiry_kind) == :session do
            Repo.update_all(from(t in UserToken, where: t.id == ^f.ref.session_id),
              set: [expires_at: expiry]
            )
          else
            Repo.update!(Ecto.Changeset.change(Repo.reload!(c), refresh_until: expiry))
          end

          {c, job, %{claim | job_id: job.id}, expiry}
        end)

      on_exit(fn ->
        unboxed(fn -> Repo.delete_all(from(j in Oban.Job, where: j.id == ^job.id)) end)
      end)

      holder =
        Task.async(fn ->
          unboxed(fn ->
            Repo.transaction(fn ->
              Repo.one!(from(j in Oban.Job, where: j.id == ^job.id, lock: "FOR UPDATE"),
                log: false
              )

              send(parent, {:holding_refresh_job, self()})

              receive do
                :release_refresh_job -> :ok
              after
                5_000 -> raise "refresh job lock timed out"
              end
            end)
          end)
        end)

      assert_receive {:holding_refresh_job, holding}, 5_000

      waiting =
        Task.async(fn ->
          unboxed(fn ->
            [[pid]] = Repo.query!("SELECT pg_backend_pid()", [], log: false).rows
            send(parent, {:refresh_job_backend, pid})

            grant = %TokenGrant{
              credentials: %{"access_token" => "NEVER-ADOPT"},
              expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
            }

            Connections.finish_refresh(claim, {:ok, grant})
          end)
        end)

      assert_receive {:refresh_job_backend, pid}, 5_000
      blocked = wait_for_block(pid)
      wait_until_expired(expiry)
      send(holding, :release_refresh_job)
      assert blocked
      assert {:ok, :ok} = Task.await(holder, 5_000)
      result = Task.await(waiting, 5_000)

      if unquote(expiry_kind) == :session,
        do: assert(result == {:error, :unauthorized}),
        else: assert(result == {:ok, :reauthorization_required})

      stored = unboxed(fn -> Repo.reload!(c) end)
      refute (stored.encrypted_credentials || "") =~ "NEVER-ADOPT"
      refute Map.has_key?(unboxed(fn -> Repo.reload!(job) end).meta, "completed_version")
    end
  end

  defp wait_until_expired(expiry) do
    if DateTime.compare(DateTime.utc_now(), expiry) == :lt do
      receive do
      after
        10 -> wait_until_expired(expiry)
      end
    end
  end

  defp attach_barrier(parent, predicate) do
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        id,
        [:agentic_assistant_platform_ve, :repo, :query],
        fn _, _, metadata, _ ->
          if Process.get(:provider_race_barrier) == true and predicate.(metadata.query) do
            Process.delete(:provider_race_barrier)
            send(parent, {:query_barrier, self()})

            receive do
              :release_query -> :ok
            after
              5_000 -> raise "test query barrier timed out"
            end
          end
        end,
        nil
      )

    id
  end

  defp wait_for_block(pid, attempts \\ 100)
  defp wait_for_block(_, 0), do: false

  defp wait_for_block(pid, attempts) do
    blocked =
      unboxed(fn ->
        [[count]] =
          Repo.query!("SELECT cardinality(pg_blocking_pids($1))", [pid], log: false).rows

        count > 0
      end)

    if blocked do
      true
    else
      receive do
      after
        10 -> wait_for_block(pid, attempts - 1)
      end
    end
  end

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)
end
