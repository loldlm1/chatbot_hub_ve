defmodule AgenticAssistantPlatformVe.AgentRuntime.CapacityTest do
  use ExUnit.Case, async: false
  @moduletag agent_capacity: true
  @moduletag timeout: 900_000
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    CapacityFixtures,
    CapacityProvider,
    ClusterCase,
    Limits,
    Run
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch

  test "two BEAM nodes sustain fifty storefront and five admin roots for ten healthy minutes" do
    assert Repo.config()[:database] == "agentic_assistant_platform_ve_test_codex_agent_capacity"
    assert Repo.config()[:pool] == DBConnection.ConnectionPool
    assert Repo.aggregate(AgenticAssistantPlatformVe.Tenants.Tenant, :count) == 0
    assert Repo.aggregate(Run, :count) == 0

    old =
      Map.new(
        [:agent_runtime, :admin_assistant_client, :ecommerce_provider],
        &{&1, Application.get_env(:agentic_assistant_platform_ve, &1)}
      )

    config = [enabled: true, executor: CapacityProvider.Executor]
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, config)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :admin_assistant_client,
      AgentRuntime.CapacityAdminClient
    )

    Application.put_env(
      :agentic_assistant_platform_ve,
      :ecommerce_provider,
      AgentRuntime.CapacityCommerce
    )

    on_exit(fn ->
      Enum.each(old, fn {key, value} ->
        if is_nil(value),
          do: Application.delete_env(:agentic_assistant_platform_ve, key),
          else: Application.put_env(:agentic_assistant_platform_ve, key, value)
      end)
    end)

    assert Limits.get(:store_roots) == 50
    assert Limits.get(:admin_roots) == 5
    assert Limits.get(:account_provider_slots) == 2
    assert Limits.active_ms("storefront") == 90_000
    assert Limits.active_ms("admin") == 600_000
    {:ok, tracker} = Agent.start(fn -> [] end)

    on_exit(fn ->
      CapacityFixtures.cleanup(Agent.get(tracker, & &1))
      Agent.stop(tracker)
    end)

    fixtures = Enum.map(1..50, &CapacityFixtures.seed(&1, tracker))
    ids = Enum.map(fixtures, & &1.scope.tenant_id)
    # Nonblocking admission leaves connections available for existing work.
    # Retain the normal eight-connection pool on each peer (24 with coordinator),
    # while all 55 roots and the original latency/deadline gates still apply.
    a = ClusterCase.start_peer!(config, pool_size: 8, queue_target: 1_000)
    on_exit(fn -> ClusterCase.stop_peer(a) end)
    b = ClusterCase.start_peer!(config, pool_size: 8, queue_target: 1_000)
    on_exit(fn -> ClusterCase.stop_peer(b) end)
    boot = Enum.map([a, b], &:peer.call(&1, ClusterCase, :preload_release_modules, [], 60_000))
    IO.puts("CAPACITY_CODE_BOOT " <> Jason.encode!(boot))
    :ok = :peer.call(a, CapacityProvider, :start, [])
    :ok = :peer.call(b, CapacityProvider, :start, [])
    sa = :peer.call(a, CapacityProvider, :sample, [])
    sb = :peer.call(b, CapacityProvider, :sample, [])
    assert sa.os_pid != sb.os_pid
    assert sa.backend_pid != sb.backend_pid
    started = System.monotonic_time(:millisecond)

    report =
      waves(fixtures, [a, b], started, %{
        waves: 0,
        roots: 0,
        latencies_us: [],
        queue_us: [],
        enqueue_first_event_us: [],
        samples: []
      })

    elapsed = System.monotonic_time(:millisecond) - started
    assert elapsed >= 600_000
    assert report.waves >= 2
    assert report.roots == report.waves * 55
    assert percentile(report.latencies_us, 0.95) <= 2_000_000

    assert Repo.aggregate(
             from(r in Run, where: r.tenant_id in ^ids and r.status != "completed"),
             :count
           ) == 0

    assert Repo.aggregate(
             from(d in Dispatch, where: d.status in ["prepared", "in_flight"]),
             :count
           ) == 0

    assert Repo.aggregate(AgentRuntime.Inference.Reservation, :count) == 0
    # Every root exercised its real tools; no claimed completion without model/tool work.
    assert Repo.aggregate(from(r in Run, where: r.tenant_id in ^ids and r.tool_calls < 1), :count) ==
             0

    assert Repo.aggregate(
             from(e in AgentRuntime.CatalogEvidence.Row,
               join: r in Run,
               on: r.id == e.run_id,
               where: e.source_tenant_id != r.tenant_id
             ),
             :count
           ) == 0

    assert Repo.aggregate(AgentRuntime.Admin.Effect, :count) == 0

    safe = %{
      elapsed_ms: elapsed,
      waves: report.waves,
      completed_roots: report.roots,
      roots_per_minute: report.roots * 60_000 / elapsed,
      admission_first_event_p50_us: percentile(report.latencies_us, 0.50),
      admission_first_event_p95_us: percentile(report.latencies_us, 0.95),
      enqueue_admission_p95_us: percentile(report.queue_us, 0.95),
      enqueue_first_event_p95_us: percentile(report.enqueue_first_event_us, 0.95),
      max_peer_memory_bytes: Enum.max(Enum.map(report.samples, & &1.memory_bytes)),
      database_roundtrip_p95_us:
        report.samples |> Enum.map(& &1.database_roundtrip_us) |> percentile(0.95),
      queued_owned_jobs: Repo.aggregate(Oban.Job, :count),
      synthetic_inference_only: true
    }

    IO.puts("CAPACITY_ACCEPTANCE " <> Jason.encode!(safe))
  end

  defp waves(fixtures, peers, started, report) do
    if report.waves > 0 and System.monotonic_time(:millisecond) - started >= 600_000 do
      report
    else
      Enum.each(peers, &:peer.call(&1, CapacityProvider, :wave, []))
      runs = CapacityFixtures.enqueue_wave(fixtures)
      ids = Enum.map(runs, & &1.id)

      groups =
        runs
        |> Enum.with_index()
        |> Enum.group_by(fn {_, i} -> rem(i, 2) end, fn {run, _} -> run.id end)

      peers
      |> Enum.with_index()
      |> Enum.each(fn {peer, i} ->
        :ok = :peer.call(peer, CapacityProvider, :start_runs, [groups[i]])
      end)

      ClusterCase.await!(
        fn ->
          counts =
            Repo.all(
              from(r in Run,
                where: r.id in ^ids,
                group_by: r.status,
                select: {r.status, count(r.id)}
              ),
              log: false
            )

          unless Enum.all?(counts, fn {status, _} -> status in ["queued", "running"] end) do
            IO.puts(
              "CAPACITY_FAILURE " <>
                Jason.encode!(%{
                  states:
                    Repo.all(
                      from(r in Run,
                        where: r.id in ^ids,
                        group_by: [r.profile, r.status, r.provider_calls],
                        select: %{
                          profile: r.profile,
                          status: r.status,
                          calls: r.provider_calls,
                          count: count(r.id)
                        }
                      )
                    ),
                  dispatches:
                    Repo.all(
                      from(d in Dispatch,
                        where: d.run_id in ^ids,
                        group_by: [d.status, d.outcome],
                        select: %{status: d.status, outcome: d.outcome, count: count(d.id)}
                      )
                    ),
                  observed_per_node:
                    Enum.map(peers, fn peer ->
                      map_size(:peer.call(peer, CapacityProvider, :observations, []))
                    end)
                })
            )

            flunk("healthy root failed before barrier: #{inspect(counts)}")
          end

          observations = Enum.map(peers, &:peer.call(&1, CapacityProvider, :observations, []))

          Enum.all?(observations, &(map_size(&1) > 0)) and
            Enum.sum(Enum.map(observations, &map_size/1)) == 55
        end,
        30_000
      )

      assert Repo.aggregate(
               from(r in Run,
                 where:
                   r.id in ^ids and r.status == "running" and r.lease_until > ^DateTime.utc_now()
               ),
               :count
             ) == 55

      assert Repo.aggregate(
               from(d in Dispatch, where: d.run_id in ^ids and d.status == "in_flight"),
               :count
             ) == 55

      assert Repo.all(
               from(r in Run,
                 where: r.id in ^ids,
                 group_by: r.profile,
                 select: {r.profile, count(r.id)}
               )
             )
             |> Map.new() == %{"storefront" => 50, "admin" => 5}

      observations =
        Enum.flat_map(peers, fn peer ->
          :peer.call(peer, CapacityProvider, :observations, []) |> Map.values()
        end)

      samples = Enum.map(peers, &:peer.call(&1, CapacityProvider, :sample, []))
      Enum.each(peers, &:peer.call(&1, CapacityProvider, :release, []))

      ClusterCase.await!(
        fn ->
          statuses = Repo.all(from(r in Run, where: r.id in ^ids, select: r.status), log: false)

          assert Enum.all?(statuses, &(&1 in ["running", "completed"])),
                 "healthy workload did not complete: #{inspect(Enum.frequencies(statuses))}"

          Enum.all?(statuses, &(&1 == "completed")) and
            Enum.all?(peers, &:peer.call(&1, CapacityProvider, :idle?, []))
        end,
        60_000
      )

      # Sustained mixed load with realistic streaming and tool waits, normal deadlines.
      assert_results(ids)

      IO.puts(
        "CAPACITY_WAVE " <>
          Jason.encode!(%{
            wave: report.waves + 1,
            completed: 55,
            elapsed_ms: System.monotonic_time(:millisecond) - started,
            first_event_p50_us: percentile(Enum.map(observations, & &1.latency_us), 0.50),
            first_event_p95_us: percentile(Enum.map(observations, & &1.latency_us), 0.95),
            enqueue_admission_p95_us: percentile(Enum.map(observations, & &1.queue_us), 0.95),
            enqueue_first_event_p95_us:
              percentile(Enum.map(observations, & &1.enqueue_first_event_us), 0.95)
          })
      )

      first_event_p95 = percentile(Enum.map(observations, & &1.latency_us), 0.95)
      if first_event_p95 > 2_000_000, do: IO.puts("CAPACITY_TIMINGS " <> Jason.encode!(samples))

      waves(fixtures, peers, started, %{
        waves: report.waves + 1,
        roots: report.roots + 55,
        latencies_us: report.latencies_us ++ Enum.map(observations, & &1.latency_us),
        queue_us: report.queue_us ++ Enum.map(observations, & &1.queue_us),
        enqueue_first_event_us:
          report.enqueue_first_event_us ++ Enum.map(observations, & &1.enqueue_first_event_us),
        samples: report.samples ++ samples
      })
    end
  end

  defp percentile(values, fraction) do
    Enum.at(Enum.sort(values), max(ceil(length(values) * fraction) - 1, 0))
  end

  defp assert_results(ids) do
    for run <- Repo.all(from(r in Run, where: r.id in ^ids), log: false) do
      if run.profile == "storefront" do
        assert {run.tool_calls, run.provider_calls} == {1, 2}

        turn =
          Repo.get!(AgenticAssistantPlatformVe.Chat.Turn, run.chat_turn_id)
          |> Repo.preload(:assistant_message)

        assert turn.status == "completed"

        assert [%{"price" => "0.00", "in_stock" => false, "available" => false}] =
                 turn.assistant_message.metadata["grounding"]["citations"]
      else
        assert {run.tool_calls, run.provider_calls} == {2, 3}

        message =
          Repo.get_by!(AgentRuntime.Admin.Message, [run_id: run.id, role: "assistant"],
            log: false
          )

        assert message.encrypted_content == "Consulta autorizada: stock cero y disponible false."
      end
    end
  end
end
