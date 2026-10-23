defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.ApprovalsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import Mox
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, AdminFixtures, Run}

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Approval,
    Approvals,
    Effect,
    EffectReconciliation,
    MockClient
  }

  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime)
    client = Application.get_env(:agentic_assistant_platform_ve, :admin_assistant_client)
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    Application.put_env(:agentic_assistant_platform_ve, :admin_assistant_client, MockClient)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)

      if client,
        do: Application.put_env(:agentic_assistant_platform_ve, :admin_assistant_client, client),
        else: Application.delete_env(:agentic_assistant_platform_ve, :admin_assistant_client)
    end)

    scope = scope_fixture()
    fixture = AdminFixtures.enqueue({:tenant, scope.tenant_id})
    {:ok, lease} = Admission.claim({:tenant, scope.tenant_id}, fixture.run.id)

    args = %{
      "resource" => "stock_locations",
      "id" => "sloc_test",
      "attributes" => %{"admin_name" => "QA label"}
    }

    operation_id = Ecto.UUID.generate()

    projection =
      AdminFixtures.projection(
        fixture.integration,
        fixture.session.actor_id,
        fixture.session.delegation_id
      )

    schemas = [
      %{
        "name" => "update_resource",
        "inputSchema" => %{"type" => "object", "properties" => %{}, "required" => []}
      }
    ]

    {:ok, state} = Agent.start_link(fn -> %{approvals: 0, writes: 0, receipt: "approved"} end)

    stub(MockClient, :request, fn _, operation, _, body, _, opts ->
      case operation do
        :authorization ->
          {:ok, projection}

        :mcp ->
          if body.method == "tools/list" do
            {:ok, %{"jsonrpc" => "2.0", "id" => body.id, "result" => %{"tools" => schemas}}}
          else
            assert opts[:operation_id] == operation_id
            Agent.update(state, &Map.update!(&1, :writes, fn n -> n + 1 end))
            {:error, :admin_transport_unavailable}
          end

        :approve ->
          assert Map.keys(body) |> Enum.sort() == [:action_digest, :approval_nonce]
          assert is_binary(body.approval_nonce) and byte_size(body.approval_nonce) >= 32
          assert body.action_digest == String.duplicate("b", 64)
          Agent.update(state, &Map.update!(&1, :approvals, fn n -> n + 1 end))
          {:ok, %{"operation_id" => operation_id, "outcome" => "approved"}}

        :receipt ->
          {:ok, %{"operation_id" => operation_id, "outcome" => Agent.get(state, & &1.receipt)}}

        :preview ->
          {:ok,
           %{
             "operation_id" => operation_id,
             "outcome" => "previewed",
             "action_digest" => String.duplicate("b", 64),
             "approval_nonce" => AdminFixtures.random(),
             "expires_at" => DateTime.to_iso8601(DateTime.add(DateTime.utc_now(), 850)),
             "changes" => %{"admin_name" => %{"before" => "Before", "after" => "QA label"}},
             "consequence" => "Changes admin and pickup labels."
           }}
      end
    end)

    interrupt = %{
      id: "review-1",
      value: %{type: "tool_approval", name: "update_resource", tool_call_id: "call-1", args: args}
    }

    Map.merge(fixture, %{
      lease: lease,
      args: args,
      operation_id: operation_id,
      interrupt: interrupt,
      state: state
    })
  end

  test "an exact native preview pauses ownership and a single human claim resumes it", f do
    assert {:ok, preview} = Approvals.preview(f.lease, f.interrupt)
    assert preview.changes["admin_name"]["after"] == "QA label"
    assert preview.target == %{"resource" => "stock_locations", "id" => "sloc_test"}
    refute Map.has_key?(preview, :approval_nonce)
    assert Repo.get!(Run, f.run.id).status == "awaiting_approval"

    assert {:ok, %{status: "approved"}} =
             Approvals.decide(f.ref, preview.id, "approve", preview.action_digest)

    assert Repo.get!(Run, f.run.id).status == "queued"

    assert {:error, :approval_unavailable} =
             Approvals.decide(f.ref, preview.id, "approve", preview.action_digest)

    assert Repo.get!(Approval, preview.id).status == "approved"
    assert Agent.get(f.state, & &1.approvals) == 1
  end

  test "an approved request with a lost native acknowledgement holds until a real terminal receipt",
       f do
    assert {:ok, preview} = Approvals.preview(f.lease, f.interrupt)
    assert {:ok, _} = Approvals.decide(f.ref, preview.id, "approve", preview.action_digest)
    assert {:ok, resumed} = Admission.claim({:tenant, f.session.tenant_id}, f.run.id)
    assert {:error, :unknown_native_effect} = Approvals.execute(resumed, f.args, "call-1")
    effect = Repo.one!(Effect)
    assert effect.status == "unknown"
    assert Repo.get!(Run, f.run.id).status == "blocked_unknown"
    assert {:ok, %{status: "unknown"}} = EffectReconciliation.reconcile(f.ref, effect.id)
    assert Repo.get!(Run, f.run.id).status == "blocked_unknown"
    Agent.update(f.state, &Map.put(&1, :receipt, "applied"))
    assert {:ok, %{status: "applied"}} = EffectReconciliation.reconcile(f.ref, effect.id)
    assert Repo.get!(Run, f.run.id).status == "failed"
    assert Repo.get!(Run, f.run.id).terminal_reason == "reconciled_applied"
    assert {:error, _} = Approvals.execute(resumed, f.args, "call-1")
    assert Agent.get(f.state, & &1.writes) == 1
  end

  test "foreign sessions and changed action digests cannot approve", f do
    assert {:ok, preview} = Approvals.preview(f.lease, f.interrupt)
    foreign = AdminFixtures.staff(f.session.tenant_id)

    assert {:error, :approval_unavailable} =
             Approvals.decide(foreign.ref, preview.id, "approve", preview.action_digest)

    assert {:error, :approval_unavailable} =
             Approvals.decide(f.ref, preview.id, "approve", "changed")

    assert Repo.get!(Approval, preview.id).status == "pending"
  end
end
