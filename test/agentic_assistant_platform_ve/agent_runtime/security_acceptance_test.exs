defmodule AgenticAssistantPlatformVe.AgentRuntime.SecurityAcceptanceTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{AgentMemory, AgentRuntime}

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    CapacityFixtures,
    Limits,
    MemoryExecution,
    Run
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Dispatch, Router, Settlement}

  test "storefront and native background saturation preserve all five admin slots" do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    {:ok, tracker} = Agent.start(fn -> [] end)
    on_exit(fn -> Agent.stop(tracker) end)
    fixtures = Enum.map(1..50, &CapacityFixtures.seed(&1, tracker))

    assert Limits.get(:store_roots) == 50
    assert Limits.get(:admin_roots) == 5
    assert Limits.get(:non_admin_provider_slots) == 50
    assert Limits.get(:background_slots) == 2
    assert Limits.get(:account_provider_slots) == 2

    [memory_a, memory_b, memory_waiting] =
      fixtures |> Enum.take(3) |> Enum.map(&memory_lease/1)

    for lease <- [memory_a, memory_b] do
      assert {:ok, permit} = Router.prepare(lease, request())
      assert Repo.get!(Dispatch, permit.id).background
    end

    assert {:error, :provider_capacity} = Router.prepare(memory_waiting, request())
    assert {:ok, _} = AgentRuntime.cancel(memory_waiting.scope, memory_waiting.run_id)

    for fixture <- Enum.drop(fixtures, 2) do
      run = CapacityFixtures.storefront(fixture)
      assert {:ok, lease} = Admission.claim(owner(fixture), run.id)
      assert {:ok, _} = Router.prepare(lease, request())
    end

    waiting_store = CapacityFixtures.storefront(Enum.at(fixtures, 5))

    assert {:error, :capacity_unavailable} =
             Admission.claim({:tenant, waiting_store.tenant_id}, waiting_store.id)

    admins =
      for fixture <- Enum.take(fixtures, 5) do
        run = CapacityFixtures.admin(fixture)
        assert {:ok, lease} = Admission.claim(owner(fixture), run.id)
        assert {:ok, permit} = Router.prepare(lease, request())
        {lease, permit}
      end

    assert Repo.aggregate(from(r in Run, where: r.status == "running"), :count) == 55
    assert Repo.aggregate(from(d in Dispatch, where: d.status == "prepared"), :count) == 55
    assert Repo.aggregate(from(d in Dispatch, where: d.background), :count) == 2
    assert Repo.aggregate(from(d in Dispatch, where: d.lane == "admin"), :count) == 5

    assert Repo.all(from(d in Dispatch, group_by: d.account_digest, select: count(d.id)))
           |> Enum.max() == 2

    fixture = Enum.at(fixtures, 5)
    %{run: next_admin} = AgentRuntime.AdminFixtures.enqueue(owner(fixture))
    assert {:error, :capacity_unavailable} = Admission.claim(owner(fixture), next_admin.id)

    # An approval wait releases execution and provider membership, but continues
    # to own its original conversation. Another authorized admin can proceed.
    [{paused, permit} | _] = admins
    assert {:ok, _} = Settlement.release_unsent(permit)
    assert {:ok, _} = AgentRuntime.pause(paused, "awaiting_approval")
    assert {:ok, replacement} = Admission.claim(owner(fixture), next_admin.id)
    assert {:ok, _} = Router.prepare(replacement, request())
    assert Repo.get!(Run, paused.run_id).status == "awaiting_approval"
    assert {:error, :stale_execution} = Router.prepare(paused, request())
    assert Repo.aggregate(from(d in Dispatch, where: d.status == "prepared"), :count) == 55
    assert Repo.aggregate(AgentRuntime.Admin.Effect, :count) == 0
  end

  defp memory_lease(%{scope: scope} = fixture) do
    session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, session, "Prefiero zapatos rojos")
    {:ok, memory} = AgentMemory.upsert_session(scope, session)

    {:ok, _} =
      AgentMemory.append_event(scope, memory, %{
        event_key: "capacity-memory:#{message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: message.content_redacted,
        source_message_ids: [message.id],
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        privacy_class: "redacted_message",
        retention_policy: "rolling_30d",
        expires_at: DateTime.add(DateTime.utc_now(:second), 30, :day)
      })

    {:ok, run} = MemoryExecution.enqueue(scope, memory)
    {:ok, lease} = Admission.claim(owner(fixture), run.id)
    {:ok, _} = MemoryExecution.context(lease)
    lease
  end

  defp owner(%{scope: scope}), do: {:tenant, scope.tenant_id}
  defp request, do: %{input_tokens: 100, max_tokens: 100}
end
