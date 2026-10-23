defmodule AgenticAssistantPlatformVe.AgentRuntime.TracesTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import Mox
  alias AgenticAssistantPlatformVe.{Accounts, AgentRuntime}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, AdminFixtures, MemoryFixtures, Traces}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.MockClient

  setup :verify_on_exit!

  setup do
    MemoryFixtures.enable()
    MemoryFixtures.configure(:admin_assistant_client, MockClient)
    scope = scope_fixture()
    f = AdminFixtures.enqueue({:tenant, scope.tenant_id})
    {:ok, lease} = Admission.claim({:tenant, scope.tenant_id}, f.run.id)
    operator = operator_fixture()
    token = Accounts.generate_user_session_token(operator)
    {:ok, owner} = Connections.owner_session(token)
    Map.merge(f, %{scope: scope, lease: lease, owner: owner, owner_token: token})
  end

  test "projection excludes bodies until authorized explicit expansion and scrubs before persistence",
       f do
    {:ok, event} =
      Traces.record(f.lease, "tool", %{phase: "finished", name: "get_resource"}, %{
        "answer" => "Contact ana@example.com; Bearer FAKE-PRIVATE-CREDENTIAL",
        "reasoning" => "HIDDEN-REASONING",
        "nested" => %{"password" => "PRIVATE-PASSWORD", "available" => false, "price" => 0},
        "long" => String.duplicate("z", 20_000)
      })

    assert {:ok, projection} = Traces.owner_show(f.owner, {:tenant, f.scope.tenant_id}, f.run.id)
    refute inspect(projection) =~ "ana@example.com"
    refute inspect(projection) =~ "FAKE-PRIVATE"
    assert [%{content_available: true}] = projection.events

    assert {:ok, content} =
             Traces.owner_content(f.owner, {:tenant, f.scope.tenant_id}, f.run.id, event.id)

    assert content.redacted
    assert content.truncated
    assert content.body["nested"]["available"] == false
    assert content.body["nested"]["price"] == 0
    raw = Repo.one!(from(c in "agent_trace_contents", select: c.encrypted_body))
    {:ok, clear} = AgenticAssistantPlatformVe.Vault.decrypt(raw)

    for secret <- [
          "HIDDEN-REASONING",
          "PRIVATE-PASSWORD",
          "ana@example.com",
          "FAKE-PRIVATE-CREDENTIAL"
        ] do
      refute clear =~ secret
    end

    Accounts.delete_user_session_token(f.owner_token)

    assert {:error, :unauthorized} =
             Traces.owner_content(f.owner, {:tenant, f.scope.tenant_id}, f.run.id, event.id)
  end

  test "unrecognized API key labels are removed before any body copy", _f do
    value = %{
      "api_key" => "PRIVATE-API-KEY",
      "apiKey" => "PRIVATE-CAMEL-KEY",
      "x-api-key" => "PRIVATE-HEADER-KEY"
    }

    for prepared <- [
          AgenticAssistantPlatformVe.AgentRuntime.TraceContent.prepare(value).body,
          AgenticAssistantPlatformVe.AgentRuntime.Admin.Content.scrub(value)
        ] do
      refute inspect(prepared) =~ "PRIVATE-"
    end
  end

  test "merchant trace reads require current native permission and fixed tenant/store binding",
       f do
    expect(MockClient, :request, fn _, :authorization, _, _, _, _ ->
      {:ok, AdminFixtures.projection(f.integration, f.session.actor_id, f.session.delegation_id)}
    end)

    assert {:error, :trace_forbidden} = Traces.merchant_list(f.ref)

    expect(MockClient, :request, 3, fn _, :authorization, _, _, _, _ ->
      {:ok,
       f.integration
       |> AdminFixtures.projection(f.session.actor_id, f.session.delegation_id)
       |> Map.put("read_agent_runtime_traces", true)}
    end)

    assert {:ok, [_]} = Traces.merchant_list(f.ref)
    assert {:ok, %{run: %{id: id}}} = Traces.merchant_show(f.ref, f.run.id)
    assert id == f.run.id
    foreign = AdminFixtures.enqueue({:tenant, scope_fixture().tenant_id})
    assert {:error, :not_found} = Traces.merchant_show(f.ref, foreign.run.id)

    assert {:error, :not_found} =
             Traces.owner_show(f.owner, {:tenant, scope_fixture().tenant_id}, f.run.id)
  end

  test "unknown capture fields cannot become metadata or confer event authority", f do
    assert {:error, :invalid_event} = Traces.record(f.lease, "reasoning", %{}, "private")

    assert {:ok, event} =
             Traces.record(f.lease, "model", %{phase: "started", authorization: "SECRET"})

    assert event.data == %{"phase" => "started"}
    assert {:ok, _} = AgentRuntime.emit(f.lease, "status", %{"status" => "running"})
  end

  test "trace content rechecks the authenticated capability after native authorization", f do
    {:ok, event} =
      Traces.record(f.lease, "tool", %{phase: "finished", name: "get_resource"}, "safe content")

    handler = "trace-renewal-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:agentic_assistant_platform_ve, :repo, :query],
        fn _, _, metadata, _ ->
          if Process.get(:rotate_trace_capability) == true and metadata[:source] == "tenants" do
            Process.delete(:rotate_trace_capability)

            Repo.update_all(
              from(s in AgenticAssistantPlatformVe.AgentRuntime.Admin.StaffSession,
                where: s.id == ^f.session.id
              ),
              set: [token_digest: :crypto.strong_rand_bytes(32)]
            )
          end
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    expect(MockClient, :request, fn _, :authorization, _, _, _, _ ->
      Process.put(:rotate_trace_capability, true)

      {:ok,
       f.integration
       |> AdminFixtures.projection(f.session.actor_id, f.session.delegation_id)
       |> Map.put("read_agent_runtime_traces", true)}
    end)

    assert {:error, :admin_authorization_required} =
             Traces.merchant_content(f.ref, f.run.id, event.id)

    refute Process.get(:rotate_trace_capability)
  end
end
