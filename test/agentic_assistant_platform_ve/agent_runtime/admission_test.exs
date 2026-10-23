defmodule AgenticAssistantPlatformVe.AgentRuntime.AdmissionTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AgentRuntime
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)
    end)

    scope = scope_fixture()
    %{scope: {:tenant, scope.tenant_id}, session: chat_session_fixture(scope)}
  end

  test "one conversation owns one queued run and its durable job", %{
    scope: scope,
    session: session
  } do
    attrs = %{profile: "storefront", chat_session_id: session.id}
    assert {:ok, run} = AgentRuntime.enqueue(scope, attrs)
    assert run.status == "queued"
    assert run.root_id == run.id
    assert {:error, :conversation_busy} = AgentRuntime.enqueue(scope, attrs)
    assert [%{args: %{"run_id" => id}}] = all_enqueued(worker: AgentRuntime.RunWorker)
    assert id == run.id
    assert Repo.aggregate(Run, :count) == 1
  end

  test "a foreign conversation or inactive owner never obtains a run", fixture do
    other = scope_fixture()

    assert {:error, :scope_unavailable} =
             AgentRuntime.enqueue({:tenant, other.tenant_id}, %{
               profile: "storefront",
               chat_session_id: fixture.session.id
             })

    Repo.update_all(
      from(t in AgenticAssistantPlatformVe.Tenants.Tenant,
        where: t.id == ^elem(fixture.scope, 1)
      ),
      set: [status: "disabled"]
    )

    assert {:error, :scope_unavailable} =
             AgentRuntime.enqueue(fixture.scope, %{
               profile: "storefront",
               chat_session_id: fixture.session.id
             })

    assert Repo.aggregate(Run, :count) == 0
  end

  test "reclaimed execution fences every late event and terminal write", %{
    scope: scope,
    session: session
  } do
    assert {:ok, run} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    assert {:ok, first} = Admission.claim(scope, run.id)
    assert {:error, :run_owned} = Admission.claim(scope, run.id)
    assert {:ok, event} = AgentRuntime.emit(first, "status", %{"status" => "running"})
    assert event.sequence == 1

    Repo.update_all(from(r in Run, where: r.id == ^run.id),
      set: [lease_until: ~U[2020-01-01 00:00:00.000000Z]]
    )

    assert {:ok, _} = Admission.recover(scope, run.id)
    assert {:ok, replacement} = Admission.claim(scope, run.id)
    assert replacement.fence > first.fence
    assert {:error, :stale_execution} = AgentRuntime.emit(first, "status", %{"status" => "late"})
    assert {:error, :stale_execution} = AgentRuntime.finish(first, "completed")
    assert {:ok, final} = AgentRuntime.finish(replacement, "completed")
    assert final.status == "completed"

    assert {:ok, _} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})
  end

  test "pausing releases processing capacity and retains conversation ownership", %{
    scope: scope,
    session: session
  } do
    assert {:ok, run} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    assert {:ok, lease} = Admission.claim(scope, run.id)
    assert {:ok, paused} = AgentRuntime.pause(lease, "awaiting_approval")
    assert paused.status == "awaiting_approval"
    assert is_nil(paused.lease_until)
    assert {:error, :stale_execution} = AgentRuntime.emit(lease, "status", %{"status" => "late"})

    assert {:error, :conversation_busy} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})
  end

  test "shared profile capacity reserves five independent admin roots", %{
    scope: scope,
    session: session
  } do
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      store_roots: 1,
      admin_roots: 1,
      account_roots: 2
    )

    assert {:ok, run} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    assert {:ok, _} = Admission.claim(scope, run.id)
    other = scope_fixture()
    other_session = chat_session_fixture(other)
    other_scope = {:tenant, other.tenant_id}

    assert {:ok, waiting} =
             AgentRuntime.enqueue(other_scope, %{
               profile: "storefront",
               chat_session_id: other_session.id
             })

    assert {:error, :capacity_unavailable} = Admission.claim(other_scope, waiting.id)
    admin_session = chat_session_fixture(other)

    assert {:ok, admin} =
             AgentRuntime.enqueue(other_scope, %{
               profile: "admin",
               chat_session_id: admin_session.id
             })

    assert {:ok, _} = Admission.claim(other_scope, admin.id)
  end

  test "children share root counters, cannot delegate, and cancellation fences them", %{
    scope: scope,
    session: session
  } do
    assert {:ok, run} =
             AgentRuntime.enqueue(scope, %{profile: "admin", chat_session_id: session.id})

    assert {:ok, parent} = Admission.claim(scope, run.id)
    assert {:ok, child} = AgentRuntime.enqueue_child(parent)
    assert {:ok, child_lease} = Admission.claim(scope, child.id)
    assert {:error, :child_depth_exceeded} = AgentRuntime.enqueue_child(child_lease)
    assert {:error, :children_active} = AgentRuntime.finish(parent, "completed")
    for _ <- 1..24, do: assert({:ok, _} = Admission.consume(child_lease, :provider_calls))
    assert {:error, :root_budget_exhausted} = Admission.consume(parent, :provider_calls)
    assert {:ok, _} = AgentRuntime.cancel(scope, run.id)
    assert {:error, :stale_execution} = AgentRuntime.finish(child_lease, "completed")
    assert Repo.get!(Run, child.id).status == "cancelled"
  end

  test "lease and queue deadlines cannot leave permanent conversation owners", %{
    scope: scope,
    session: session
  } do
    assert {:ok, run} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    Repo.update_all(from(r in Run, where: r.id == ^run.id),
      set: [queued_until: ~U[2020-01-01 00:00:00.000000Z]]
    )

    assert {:error, :queue_expired} = Admission.claim(scope, run.id)
    assert {:ok, 1} = AgentRuntime.RecoveryWorker.sweep()
    assert Repo.get!(Run, run.id).status == "expired"

    assert {:ok, _} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})
  end

  test "recovering a parent cannot revive its old children", %{scope: scope, session: session} do
    assert {:ok, run} =
             AgentRuntime.enqueue(scope, %{profile: "admin", chat_session_id: session.id})

    assert {:ok, parent} = Admission.claim(scope, run.id)
    assert {:ok, child} = AgentRuntime.enqueue_child(parent)
    assert {:ok, old_child} = Admission.claim(scope, child.id)

    Repo.update_all(from(r in Run, where: r.id == ^run.id),
      set: [lease_until: ~U[2020-01-01 00:00:00.000000Z]]
    )

    assert {:ok, _} = Admission.recover(scope, run.id)
    assert {:ok, _} = Admission.claim(scope, run.id)
    assert {:error, :stale_execution} = Admission.consume(old_child, :tool_calls)
    assert {:error, :stale_execution} = AgentRuntime.finish(old_child, "completed")
  end

  test "a disabled scope is cancelled without rolling back the recovery batch", %{
    scope: scope,
    session: session
  } do
    assert {:ok, run} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    assert {:ok, _} = Admission.claim(scope, run.id)

    Repo.update_all(from(r in Run, where: r.id == ^run.id),
      set: [lease_until: ~U[2020-01-01 00:00:00.000000Z]]
    )

    Repo.update_all(
      from(t in AgenticAssistantPlatformVe.Tenants.Tenant, where: t.id == ^elem(scope, 1)),
      set: [status: "disabled"]
    )

    assert {:ok, 1} = AgentRuntime.RecoveryWorker.sweep()
    assert Repo.get!(Run, run.id).status == "cancelled"
  end

  test "session revocation and the runtime kill switch fence already issued work", %{
    scope: scope,
    session: session
  } do
    assert {:ok, run} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    Repo.update_all(
      from(s in AgenticAssistantPlatformVe.Chat.Session, where: s.id == ^session.id),
      set: [status: "closed"]
    )

    assert {:error, :scope_unavailable} = Admission.claim(scope, run.id)

    Repo.update_all(
      from(s in AgenticAssistantPlatformVe.Chat.Session, where: s.id == ^session.id),
      set: [status: "active"]
    )

    assert {:ok, lease} = Admission.claim(scope, run.id)
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: false)
    assert {:error, :runtime_disabled} = Admission.consume(lease, :provider_calls)

    assert {:error, :runtime_disabled} =
             AgentRuntime.emit(lease, "status", %{"status" => "running"})

    assert {:ok, 1} = AgentRuntime.RecoveryWorker.sweep()
    assert Repo.get!(Run, run.id).status == "cancelled"
  end

  test "per-scope root fairness and queued roots are bounded independently", %{
    scope: scope,
    session: session
  } do
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      store_scope_roots: 1,
      admin_scope_roots: 1,
      queue_roots: 1
    )

    tenant_scope =
      AgenticAssistantPlatformVe.Tenants.scope_for_tenant(
        Repo.get!(AgenticAssistantPlatformVe.Tenants.Tenant, elem(scope, 1))
      )

    another = chat_session_fixture(tenant_scope)

    assert {:ok, first} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    assert {:error, :queue_full} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: another.id})

    assert {:ok, _} = Admission.claim(scope, first.id)

    assert {:ok, second} =
             AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: another.id})

    assert {:error, :capacity_unavailable} = Admission.claim(scope, second.id)
  end

  test "recovery is durably scheduled once with no credentials or content in job args" do
    assert {:ok, first} = AgentRuntime.RecoveryScheduler.enqueue()
    assert {:ok, second} = AgentRuntime.RecoveryScheduler.enqueue()
    assert first.id == second.id
    assert first.args == %{}
    assert first.queue == "runtime_maintenance"
  end

  test "child jobs have worker capacity independent of their waiting parents", f do
    assert {:ok, run} =
             AgentRuntime.enqueue(f.scope, %{profile: "admin", chat_session_id: f.session.id})

    assert {:ok, lease} = Admission.claim(f.scope, run.id)
    assert {:ok, child} = AgentRuntime.enqueue_child(lease)

    assert [%{queue: "agent_children"}] =
             Enum.filter(
               all_enqueued(worker: AgentRuntime.RunWorker),
               &(&1.args["run_id"] == child.id)
             )

    assert {:error, :children_active} = AgentRuntime.pause(lease, "awaiting_approval")
  end
end
