defmodule AgenticAssistantPlatformVe.AgentRuntime.ClusterRecoveryTest do
  use ExUnit.Case, async: false
  @moduletag agent_cluster: true
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    ClusterCase,
    ClusterExecutor,
    Run,
    RunEvent,
    RecoveryWorker
  }

  test "two independent BEAM nodes share ownership and Oban recovers a lost worker from Postgres" do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    config = [enabled: true, executor: ClusterExecutor, heartbeat_ms: 100, lease_ms: 1500]
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, config)
    scope = AgenticAssistantPlatformVe.TenantsFixtures.scope_fixture()
    session = AgenticAssistantPlatformVe.ChatFixtures.chat_session_fixture(scope)
    owner = {:tenant, scope.tenant_id}

    on_exit(fn ->
      # Peers/workers stop before deleting exactly this committed synthetic cohort.
      ids = Repo.all(from(r in Run, where: r.tenant_id == ^scope.tenant_id, select: r.id))

      Repo.delete_all(
        from(j in Oban.Job,
          where: fragment("?->>'run_id' = ANY(?)", j.args, type(^ids, {:array, :string}))
        )
      )

      Repo.delete_all(
        from(t in AgenticAssistantPlatformVe.Tenants.Tenant, where: t.id == ^scope.tenant_id)
      )

      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)
    end)

    first = ClusterCase.start_peer!(Keyword.put(config, :cluster_hold?, true))
    on_exit(fn -> ClusterCase.stop_peer(first) end)
    second = ClusterCase.start_peer!(config)
    on_exit(fn -> ClusterCase.stop_peer(second) end)
    identity_a = :peer.call(first, ClusterCase, :identity, [])
    identity_b = :peer.call(second, ClusterCase, :identity, [])
    assert identity_a.os_pid != identity_b.os_pid
    assert identity_a.backend_pid != identity_b.backend_pid

    assert {:ok, run} =
             AgentRuntime.enqueue(owner, %{profile: "storefront", chat_session_id: session.id})

    assert {:error, :conversation_busy} =
             :peer.call(second, AgentRuntime, :enqueue, [
               owner,
               %{profile: "storefront", chat_session_id: session.id}
             ])

    :ok = ClusterCase.start_workers!(first)

    ClusterCase.await!(fn ->
      Repo.exists?(from(c in AgentRuntime.CheckpointStore.Row, where: c.run_id == ^run.id))
    end)

    before = Repo.get!(Run, run.id)
    assert before.status == "running"
    :ok = :peer.stop(first)

    ClusterCase.await!(fn ->
      current = Repo.get!(Run, run.id)
      DateTime.compare(current.lease_until, DateTime.utc_now()) != :gt
    end)

    assert {:ok, 1} = :peer.call(second, RecoveryWorker, :sweep, [])
    :ok = ClusterCase.start_workers!(second)
    ClusterCase.await!(fn -> Repo.get!(Run, run.id).status == "completed" end)
    completed = Repo.get!(Run, run.id)
    assert completed.fence > before.fence

    assert Repo.aggregate(
             from(e in RunEvent, where: e.run_id == ^run.id and e.kind == "status"),
             :count
           ) == 1

    ClusterCase.await!(fn ->
      Repo.exists?(
        from(j in Oban.Job,
          where:
            j.worker == ^Oban.Worker.to_string(AgentRuntime.RunWorker) and
              j.state == "completed" and fragment("?->>'run_id' = ?", j.args, ^run.id)
        )
      )
    end)
  end
end
