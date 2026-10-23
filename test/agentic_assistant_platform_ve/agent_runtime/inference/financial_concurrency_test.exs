defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.FinancialConcurrencyTest do
  use ExUnit.Case, async: false
  @moduletag agent_cluster: true
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Accounts, AgentRuntime, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Allowances,
    Connections,
    Dispatch,
    ProviderConnection,
    Reservation,
    Router
  }

  test "independent PostgreSQL transactions cannot overspend the final dollar" do
    assert Repo.config()[:pool] == DBConnection.ConnectionPool
    assert Repo.config()[:pool_size] >= 6
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])

    old_prices =
      Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      lease_ms: 60_000
    )

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/race" => %{
        provider: "synthetic-provider",
        valid_until: ~U[2099-01-01 00:00:00Z],
        prompt_usd_per_million: "0",
        completion_usd_per_million: "0",
        request_usd: "1",
        max_input_tokens: 16_000,
        max_tokens: 100,
        charged_output_bound: 100,
        input_bound: "twice_wire_bytes_plus_1024",
        all_billable_dimensions: "text_only_qualified"
      }
    })

    scope = AgenticAssistantPlatformVe.TenantsFixtures.scope_fixture()
    user = AgenticAssistantPlatformVe.AccountsFixtures.operator_fixture()
    owner = {:tenant, scope.tenant_id}

    on_exit(fn ->
      cleanup(scope.tenant_id, user.id)
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old)

      Application.put_env(
        :agentic_assistant_platform_ve,
        :qualified_openrouter_pricing,
        old_prices
      )
    end)

    {:ok, ref} = Connections.owner_session(Accounts.generate_user_session_token(user))
    {:ok, public} = Connections.put_api_key(ref, owner, :openrouter, "PRIVATE-SYNTHETIC-RACE")
    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => "synthetic/race", "reasoning" => "low", "context_window" => 16_000}
    digest = AgentRuntime.Inference.ProfileProof.digest(selection) |> Base.encode16(case: :lower)

    proof = %{
      "completed" => true,
      "auth_version" => connection.auth_version,
      "selection_digest" => digest
    }

    connection
    |> Ecto.Changeset.change(
      status: "ready",
      selections: %{"storefront" => selection},
      proofs: %{"storefront" => proof}
    )
    |> Repo.update!()

    {:ok, _} = Allowances.configure(ref, owner, true)
    bucket = Repo.get_by!(Allowances.Bucket, tenant_id: scope.tenant_id)
    Repo.update!(Ecto.Changeset.change(bucket, spent_micros: 9_000_000))

    leases =
      for _ <- 1..5 do
        session = AgenticAssistantPlatformVe.ChatFixtures.chat_session_fixture(scope)

        {:ok, run} =
          AgentRuntime.enqueue(owner, %{profile: "storefront", chat_session_id: session.id})

        Repo.update!(Ecto.Changeset.change(run, selected_provider: "openrouter"))
        {:ok, lease} = Admission.claim(owner, run.id)
        lease
      end

    parent = self()

    tasks =
      Enum.map(leases, fn lease ->
        Task.async(fn ->
          Repo.checkout(fn ->
            %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)
            send(parent, {:ready, self(), backend})

            receive do
              :go -> Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
            after
              10_000 -> raise "financial race barrier timed out"
            end
          end)
        end)
      end)

    try do
      backends =
        for _ <- tasks do
          receive do
            {:ready, pid, backend} -> {pid, backend}
          after
            10_000 -> flunk("financial connections did not reach their barrier")
          end
        end

      assert length(Enum.uniq_by(backends, &elem(&1, 1))) == 5
      Enum.each(backends, fn {pid, _} -> send(pid, :go) end)
      results = Enum.map(tasks, &Task.await(&1, 10_000))
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, :allowance_exhausted})) == 4

      assert {:ok, %{held_micros: 1_000_000, spent_micros: 9_000_000, available_micros: 0}} =
               Allowances.status(ref, owner)

      assert Repo.aggregate(
               from(d in Dispatch,
                 join: r in Run,
                 on: r.id == d.run_id,
                 where: r.tenant_id == ^scope.tenant_id
               ),
               :count
             ) == 1
    after
      Enum.each(tasks, &Task.shutdown(&1, :brutal_kill))
    end
  end

  defp cleanup(tenant_id, user_id) do
    ids = Repo.all(from(r in Run, where: r.tenant_id == ^tenant_id, select: r.id))
    dispatches = Repo.all(from(d in Dispatch, where: d.run_id in ^ids, select: d.id))

    Repo.delete_all(
      from(j in Oban.Job,
        where: fragment("?->>'run_id' = ANY(?)", j.args, type(^ids, {:array, :string}))
      )
    )

    Repo.delete_all(from(r in Reservation, where: r.dispatch_id in ^dispatches))
    Repo.delete_all(from(d in Dispatch, where: d.id in ^dispatches))
    Repo.delete_all(from(b in Allowances.Bucket, where: b.tenant_id == ^tenant_id))
    Repo.delete_all(from(p in Allowances.Policy, where: p.tenant_id == ^tenant_id))

    Repo.delete_all(
      from(t in AgenticAssistantPlatformVe.Tenants.Tenant, where: t.id == ^tenant_id)
    )

    Repo.delete_all(from(u in AgenticAssistantPlatformVe.Accounts.User, where: u.id == ^user_id))
  end
end
