defmodule AgenticAssistantPlatformVe.AgentRuntime.ProviderRecoveryTest do
  use ExUnit.Case, async: false
  @moduletag agent_cluster: true
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Accounts, AgentRuntime, Repo}

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    CapacityFixtures,
    ClusterCase,
    CrashProvider,
    RecoveryWorker,
    Run
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Allowances,
    Connections,
    Dispatch,
    ProfileProof,
    ProviderConnection,
    Reservation,
    Router,
    Settlement
  }

  test "node loss expires the provider slot while retaining its unknown funded liability" do
    assert Repo.config()[:database] == "agentic_assistant_platform_ve_test_codex_agent_cluster"
    assert Repo.config()[:pool] == DBConnection.ConnectionPool
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])

    prices =
      Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})

    config = [
      enabled: true,
      executor: CrashProvider.Executor,
      heartbeat_ms: 100,
      lease_ms: 1_500,
      provider_slots: 1,
      non_admin_provider_slots: 1,
      account_provider_slots: 1
    ]

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, config)

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/crash" => %{
        provider: "synthetic-provider",
        valid_until: ~U[2099-01-01 00:00:00Z],
        prompt_usd_per_million: "0",
        completion_usd_per_million: "0",
        request_usd: "1",
        max_input_tokens: 16_000,
        max_tokens: 16_000,
        charged_output_bound: 16_000,
        input_bound: "twice_wire_bytes_plus_1024",
        all_billable_dimensions: "text_only_qualified"
      }
    })

    {:ok, tracker} = Agent.start(fn -> [] end)
    email = "provider-crash-#{Ecto.UUID.generate()}@example.test"

    on_exit(fn ->
      ids = Agent.get(tracker, & &1)
      runs = Repo.all(from(r in Run, where: r.tenant_id in ^ids, select: r.id))
      dispatches = Repo.all(from(d in Dispatch, where: d.run_id in ^runs, select: d.id))
      Repo.delete_all(from(r in Reservation, where: r.dispatch_id in ^dispatches))
      Repo.delete_all(from(b in Allowances.Bucket, where: b.tenant_id in ^ids))
      Repo.delete_all(from(p in Allowances.Policy, where: p.tenant_id in ^ids))
      CapacityFixtures.cleanup(ids)
      Agent.stop(tracker)
      Repo.delete_all(from(u in Accounts.User, where: u.email == ^email))
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old)
      Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, prices)
    end)

    fixture = CapacityFixtures.seed(6, tracker)
    owner = {:tenant, fixture.scope.tenant_id}
    user = AgenticAssistantPlatformVe.AccountsFixtures.operator_fixture(%{email: email})

    {:ok, ref} = Connections.owner_session(Accounts.generate_user_session_token(user))
    {:ok, public} = Connections.put_api_key(ref, owner, :openrouter, "SYNTHETIC-CRASH-ONLY")
    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => "synthetic/crash", "reasoning" => "low", "context_window" => 131_072}

    proof = %{
      "completed" => true,
      "auth_version" => connection.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    Repo.update!(
      Ecto.Changeset.change(connection,
        status: "ready",
        selections: %{"storefront" => selection},
        proofs: %{"storefront" => proof}
      )
    )

    {:ok, _} = Allowances.configure(ref, owner, true)
    run = fallback_run(fixture)
    first = ClusterCase.start_peer!(config)
    on_exit(fn -> ClusterCase.stop_peer(first) end)
    second = ClusterCase.start_peer!(config)
    on_exit(fn -> ClusterCase.stop_peer(second) end)
    :ok = :peer.call(first, AgentRuntime.CapacityProvider, :start, [])
    :ok = ClusterCase.start_workers!(first)

    ClusterCase.await!(fn ->
      Repo.exists?(from(d in Dispatch, where: d.run_id == ^run.id and d.status == "in_flight")) and
        :peer.call(first, CrashProvider, :ready?, []) and
        map_size(:peer.call(first, AgentRuntime.CapacityProvider, :observations, [])) == 1
    end)

    {lease, permit} = :peer.call(first, CrashProvider, :snapshot, [])
    assert Repo.get!(Run, run.id).provider_calls == 1
    assert {:ok, %{held_micros: 1_000_000, spent_micros: 0}} = Allowances.status(ref, owner)

    :ok = :peer.stop(first)

    ClusterCase.await!(fn ->
      current = Repo.get!(Run, run.id)
      DateTime.compare(current.lease_until, DateTime.utc_now()) != :gt
    end)

    assert {:ok, 1} = :peer.call(second, RecoveryWorker, :sweep, [])
    assert Repo.get!(Dispatch, permit.id).status == "unknown"
    assert Repo.get!(Run, run.id).fence > lease.fence
    assert {:error, :stale_execution} = Router.start(permit, lease, "SYNTHETIC-LATE-SEND")
    assert {:error, :dispatch_may_have_been_sent} = Settlement.release_unsent(permit)
    assert {:ok, %{held_micros: 1_000_000, spent_micros: 0}} = Allowances.status(ref, owner)

    # Unknown cost continues to consume money, but cannot orphan a provider slot.
    next = fallback_run(fixture)
    assert {:ok, replacement} = Admission.claim(owner, next.id)
    assert {:ok, _} = Router.prepare(replacement, %{input_tokens: 100, max_tokens: 100})
    assert {:ok, %{held_micros: 2_000_000, spent_micros: 0}} = Allowances.status(ref, owner)
    assert Repo.get!(Dispatch, permit.id).status == "unknown"
    assert Repo.aggregate(from(d in Dispatch, where: not is_nil(d.sent_at)), :count) == 1
    assert Repo.aggregate(AgentRuntime.Admin.Effect, :count) == 0
  end

  defp fallback_run(fixture) do
    run = CapacityFixtures.storefront(fixture)
    Repo.update!(Ecto.Changeset.change(run, selected_provider: "openrouter"))
  end
end
