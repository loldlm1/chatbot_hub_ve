defmodule AgenticAssistantPlatformVe.AgentRuntime.CheckpointStoreTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.AgentRuntime
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, CheckpointStore, Run}
  alias BeamWeaver.Checkpoint

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)
    end)

    tenant = scope_fixture()
    scope = {:tenant, tenant.tenant_id}
    session = chat_session_fixture(tenant)

    {:ok, run} =
      AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    {:ok, lease} = Admission.claim(scope, run.id)

    %{
      scope: scope,
      run: run,
      lease: lease,
      saver: CheckpointStore.new(lease),
      config: %{"configurable" => %{"thread_id" => run.id}}
    }
  end

  test "durable parent and task writes survive replacement and fence stale writers", f do
    first = checkpoint("first", %{"counter" => 0})
    assert {:ok, first_config} = Checkpoint.put(f.saver, f.config, first, %{"step" => 1}, %{})

    assert :ok =
             Checkpoint.put_writes(
               f.saver,
               first_config,
               [{"counter", 1}],
               "finished-sibling",
               "tool:path"
             )

    second = checkpoint("second", %{}) |> Map.put("channel_deltas", %{"counter" => [2]})

    assert {:ok, second_config} =
             Checkpoint.put(f.saver, first_config, second, %{"step" => 2}, %{})

    Repo.update_all(from(r in Run, where: r.id == ^f.run.id),
      set: [lease_until: ~U[2020-01-01 00:00:00.000000Z]]
    )

    assert {:ok, _} = Admission.recover(f.scope, f.run.id)
    assert {:ok, replacement} = Admission.claim(f.scope, f.run.id)
    saver = CheckpointStore.new(replacement)

    assert {:error, :stale_execution} =
             Checkpoint.put_writes(f.saver, first_config, [{"counter", 99}], "late", "")

    assert {:error, :stale_execution} = Checkpoint.fetch_tuple(f.saver, second_config)
    assert {:ok, tuple} = Checkpoint.fetch_tuple(saver, second_config)
    assert tuple.parent_config == first_config
    assert {:ok, raw_tuple} = CheckpointStore.fetch_tuple(saver, second_config)
    assert raw_tuple.parent_pending_writes == [{"finished-sibling", "counter", 1}]
    assert {:ok, first_tuple} = Checkpoint.fetch_tuple(saver, first_config)

    assert [%BeamWeaver.Checkpoint.PendingWrite{path: "tool:path", value: 1}] =
             first_tuple.pending_write_records

    history = Checkpoint.get_delta_channel_history(saver, second_config, ["counter"])
    assert history["counter"].seed == 0
    assert Enum.map(history["counter"].writes, & &1.value) == [1, 2]
    assert {:ok, [latest, older]} = Checkpoint.list_result(saver, f.config, limit: 2)
    assert latest.checkpoint["id"] == "second"
    assert older.checkpoint["id"] == "first"
    assert {:ok, [_, _]} = Checkpoint.list_result(saver, second_config, [])
    assert {:ok, [before]} = Checkpoint.list_result(saver, second_config, before: second_config)
    assert before.checkpoint["id"] == "first"
  end

  test "a config cannot widen bound run ownership, including nil history listing", f do
    assert {:ok, _} = Checkpoint.put(f.saver, f.config, checkpoint("one", %{}), %{}, %{})
    foreign = put_in(f.config, ["configurable", "thread_id"], Ecto.UUID.generate())
    assert {:error, :checkpoint_scope_mismatch} = Checkpoint.fetch_tuple(f.saver, foreign)

    assert {:error, :checkpoint_scope_mismatch} =
             Checkpoint.put(f.saver, foreign, checkpoint("two", %{}), %{}, %{})

    assert {:ok, [_]} = Checkpoint.list_result(f.saver, nil, [])
  end

  test "incompatible versions, secret fields and hidden reasoning fail without persistence", f do
    assert {:error, :incompatible_checkpoint} =
             Checkpoint.put(f.saver, f.config, %{checkpoint("bad", %{}) | "v" => 99}, %{}, %{})

    assert {:error, :unsafe_checkpoint} =
             Checkpoint.put(
               f.saver,
               f.config,
               checkpoint("bad", %{"authorization" => "private-fixture"}),
               %{},
               %{}
             )

    assert {:error, :unsafe_checkpoint} =
             Checkpoint.put(
               f.saver,
               f.config,
               checkpoint("bad", %{"reasoning_content" => "private-thought"}),
               %{},
               %{}
             )

    assert {:ok, []} = Checkpoint.list_result(f.saver, nil, [])
  end

  test "native parallel graph resumes only unfinished work and reconstructs delta history", f do
    alias BeamWeaver.Graph
    alias BeamWeaver.Graph.{Compiled, Channels.DeltaChannel}

    graph = fn saver ->
      Graph.new()
      |> Graph.add_channel(
        :items,
        DeltaChannel.new(fn accumulated, writes -> accumulated ++ Enum.concat(writes) end,
          initial: [],
          snapshot_frequency: 1_000
        )
      )
      |> Graph.add_node(:seed, fn _ -> %{items: ["seed"]} end)
      |> Graph.add_node(:good, fn _, runtime ->
        send(runtime.context.owner, :good_executed)
        %{items: ["good"]}
      end)
      |> Graph.add_node(:bad, fn _, runtime ->
        if runtime.context.fail?, do: {:error, :synthetic_failure}, else: %{items: ["bad"]}
      end)
      |> Graph.add_node(:finish, fn _ -> %{} end)
      |> Graph.add_edge(Graph.start(), :seed)
      |> Graph.add_edge(:seed, :good)
      |> Graph.add_edge(:seed, :bad)
      |> Graph.add_join([:good, :bad], :finish)
      |> Graph.add_edge(:finish, Graph.end_node())
      |> Graph.compile!(checkpointer: saver)
    end

    assert {:error, _} =
             Compiled.invoke(graph.(f.saver), %{},
               config: f.config,
               context: %{owner: self(), fail?: true}
             )

    assert_received :good_executed
    assert {:ok, state} = Compiled.get_state(graph.(f.saver), f.config)
    assert state.values.items == ["seed", "good"]
    assert state.next == ["bad"]

    Repo.update_all(from(r in Run, where: r.id == ^f.run.id),
      set: [lease_until: ~U[2020-01-01 00:00:00.000000Z]]
    )

    assert {:ok, _} = Admission.recover(f.scope, f.run.id)
    assert {:ok, replacement} = Admission.claim(f.scope, f.run.id)
    resumed_graph = graph.(CheckpointStore.new(replacement))

    assert {:ok, result} =
             Compiled.resume(resumed_graph, nil,
               config: f.config,
               context: %{owner: self(), fail?: false}
             )

    assert result.items == ["seed", "good", "bad"]
    refute_received :good_executed
    assert {:ok, final} = Compiled.get_state(graph.(CheckpointStore.new(replacement)), f.config)
    assert final.values.items == ["seed", "good", "bad"]
  end

  test "pending writes have an aggregate bound and a rejected batch is atomic", f do
    assert {:ok, config} = Checkpoint.put(f.saver, f.config, checkpoint("bounded", %{}), %{}, %{})
    payload = String.duplicate("x", 600_000)

    assert {:error, :checkpoint_limit} =
             Checkpoint.put_writes(
               f.saver,
               config,
               Enum.map(1..16, fn n -> {"channel-#{n}", payload} end),
               "oversized",
               ""
             )

    assert {:ok, tuple} = Checkpoint.fetch_tuple(f.saver, config)
    assert tuple.pending_writes == []
  end

  test "history budgets repeated parent pending writes before decoding", f do
    assert {:ok, parent} = Checkpoint.put(f.saver, f.config, checkpoint("parent", %{}), %{}, %{})

    assert :ok =
             Checkpoint.put_writes(
               f.saver,
               parent,
               [{"data", String.duplicate("x", 600_000)}],
               "parent-task",
               ""
             )

    for index <- 1..16 do
      assert {:ok, _} =
               Checkpoint.put(f.saver, parent, checkpoint("fork-#{index}", %{}), %{}, %{})
    end

    assert {:error, :checkpoint_limit} = Checkpoint.list_result(f.saver, f.config, limit: 16)
  end

  defp checkpoint(id, values) do
    %{
      "v" => 1,
      "id" => id,
      "ts" => "2026-10-23T00:00:00Z",
      "channel_values" => values,
      "channel_versions" => %{},
      "versions_seen" => %{},
      "next" => []
    }
  end
end
