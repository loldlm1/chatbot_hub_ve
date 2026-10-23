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
