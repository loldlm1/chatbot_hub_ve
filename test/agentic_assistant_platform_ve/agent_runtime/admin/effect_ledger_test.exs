defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.EffectLedgerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AgentRuntime
  alias AgenticAssistantPlatformVe.AgentRuntime.Run
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, AdminFixtures}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Approval, Effect}

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)
    end)

    :ok
  end

  test "cancellation cannot release conversation ownership marked as an unknown effect" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    owner = {:tenant, scope.tenant_id}
    attrs = %{profile: "storefront", chat_session_id: session.id}
    assert {:ok, run} = AgentRuntime.enqueue(owner, attrs)
    run |> change(status: "blocked_unknown") |> Repo.update!()

    assert {:ok, %Run{status: "blocked_unknown"}} = AgentRuntime.cancel(owner, run.id)
    assert {:error, :conversation_busy} = AgentRuntime.enqueue(owner, attrs)
  end

  test "committed dispatch intent holds ownership through finish, cancellation and recovery" do
    scope = scope_fixture()
    owner = {:tenant, scope.tenant_id}
    fixture = AdminFixtures.enqueue(owner)
    assert {:ok, lease} = Admission.claim(owner, fixture.run.id)

    approval =
      Repo.insert!(%Approval{
        run_id: fixture.run.id,
        session_id: fixture.session.id,
        operation_id: Ecto.UUID.generate(),
        interrupt_id: "review",
        tool_call_id: "call",
        manifest_digest: "manifest",
        authority_digest: "authority",
        action_digest: "action",
        decision_digest: :crypto.strong_rand_bytes(32),
        status: "consumed",
        expires_at: DateTime.add(DateTime.utc_now(), 900),
        content_expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

    Repo.insert!(%Effect{
      root_id: fixture.run.id,
      run_id: fixture.run.id,
      approval_id: approval.id,
      operation_id: approval.operation_id,
      action_digest: approval.action_digest
    })

    assert Repo.get!(Run, fixture.run.id).status == "running"
    assert {:ok, %Run{status: "blocked_unknown"}} = AgentRuntime.finish(lease, "completed")
    assert {:ok, %Run{status: "blocked_unknown"}} = AgentRuntime.cancel(owner, fixture.run.id)
    assert {:error, :stale_execution} = Admission.consume(lease, :provider_calls)
    assert {:error, :run_owned} = Admission.recover(owner, fixture.run.id)
    assert Repo.aggregate(Run, :count) == 1
    assert length(all_enqueued(worker: AgentRuntime.RunWorker)) == 1
  end

  test "lease recovery sees intent before requeueing even when execution was still running" do
    scope = scope_fixture()
    owner = {:tenant, scope.tenant_id}
    fixture = AdminFixtures.enqueue(owner)
    assert {:ok, _} = Admission.claim(owner, fixture.run.id)

    approval =
      Repo.insert!(%Approval{
        run_id: fixture.run.id,
        session_id: fixture.session.id,
        operation_id: Ecto.UUID.generate(),
        interrupt_id: "review",
        tool_call_id: "call",
        manifest_digest: "manifest",
        authority_digest: "authority",
        action_digest: "action",
        decision_digest: :crypto.strong_rand_bytes(32),
        status: "consumed",
        expires_at: DateTime.add(DateTime.utc_now(), 900),
        content_expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

    Repo.insert!(%Effect{
      root_id: fixture.run.id,
      run_id: fixture.run.id,
      approval_id: approval.id,
      operation_id: approval.operation_id,
      action_digest: approval.action_digest
    })

    fixture.run |> change(lease_until: ~U[2020-01-01 00:00:00.000000Z]) |> Repo.update!()
    assert {:ok, %Run{status: "blocked_unknown"}} = Admission.recover(owner, fixture.run.id)
    assert length(all_enqueued(worker: AgentRuntime.RunWorker)) == 1
  end

  test "loss of staff session authority cannot strand a running dispatch outside the unknown hold" do
    scope = scope_fixture()
    owner = {:tenant, scope.tenant_id}
    fixture = AdminFixtures.enqueue(owner)
    assert {:ok, _} = Admission.claim(owner, fixture.run.id)

    approval =
      Repo.insert!(%Approval{
        run_id: fixture.run.id,
        session_id: fixture.session.id,
        operation_id: Ecto.UUID.generate(),
        interrupt_id: "review",
        tool_call_id: "call",
        manifest_digest: "manifest",
        authority_digest: "authority",
        action_digest: "action",
        decision_digest: :crypto.strong_rand_bytes(32),
        status: "consumed",
        expires_at: DateTime.add(DateTime.utc_now(), 900),
        content_expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

    Repo.insert!(%Effect{
      root_id: fixture.run.id,
      run_id: fixture.run.id,
      approval_id: approval.id,
      operation_id: approval.operation_id,
      action_digest: approval.action_digest
    })

    assert :ok = AgentRuntime.Admin.Sessions.revoke(fixture.ref)
    assert :ok = AgentRuntime.RunWorker.perform(%Oban.Job{args: %{"run_id" => fixture.run.id}})
    assert Repo.get!(Run, fixture.run.id).status == "blocked_unknown"
  end
end
