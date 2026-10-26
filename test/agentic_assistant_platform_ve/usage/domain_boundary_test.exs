defmodule AgenticAssistantPlatformVe.Usage.DomainBoundaryTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Chat, Tenants, Usage}
  alias AgenticAssistantPlatformVe.Usage.Event
  alias Ecto.Adapters.SQL.Sandbox

  test "duplicate recovery leaves a real surrounding transaction usable" do
    assert {:error, :fixture_complete} =
             Sandbox.unboxed_run(Repo, fn ->
               Repo.transaction(fn ->
                 scope = scope_fixture()

                 attrs = %{
                   event_type: "chat.message",
                   source: "chat",
                   idempotency_key: "owned-repeat",
                   message_count: 1
                 }

                 assert {:ok, first} = Usage.record_event(scope, attrs)
                 assert {:ok, second} = Usage.record_event(scope, attrs)
                 assert first.id == second.id

                 assert {:ok, _} =
                          Usage.record_event(scope, %{attrs | idempotency_key: "owned-next"})

                 assert Repo.aggregate(
                          from(e in Event, where: e.tenant_id == ^scope.tenant_id),
                          :count
                        ) == 2

                 Repo.rollback(:fixture_complete)
               end)
             end)
  end

  test "typed domain wrappers cannot attribute another tenant's records" do
    scope = scope_fixture()
    other = scope_fixture()
    now = DateTime.utc_now(:second)
    message = %Chat.Message{id: 1, tenant_id: scope.tenant_id, role: "user", inserted_at: now}

    trace = %AgenticAssistantPlatformVe.RAG.RetrievalTrace{
      id: 1,
      tenant_id: scope.tenant_id,
      public_id: "rag_trace_synthetic",
      inserted_at: now,
      result_count: 0
    }

    integration = %AgenticAssistantPlatformVe.Integrations.Event{
      id: 1,
      tenant_id: scope.tenant_id,
      received_at: now,
      event_type: "catalog.sync_request",
      status: "received"
    }

    assert {:error, :forbidden} = Usage.record_message(other, message)
    assert {:error, :forbidden} = Usage.record_retrieval(other, trace)
    assert {:error, :forbidden} = Usage.record_integration_event(other, integration)
    assert Repo.aggregate(from(e in Event, where: e.tenant_id == ^other.tenant_id), :count) == 0
  end

  test "message inserts record one event and repeat recording remains idempotent" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})
    {:ok, %{message: message}} = Chat.append_user_message(scope, session, "Texto sintético")

    query =
      from(e in Event, where: e.tenant_id == ^scope.tenant_id and e.event_type == "chat.message")

    assert Repo.aggregate(query, :count) == 1
    assert {:ok, _} = Usage.record_message(scope, message)
    assert {:ok, _} = Usage.record_message(scope, message)
    assert Repo.aggregate(query, :count) == 1
  end

  test "event writes revalidate an active tenant identity" do
    scope = scope_fixture()
    {:ok, _} = Tenants.disable_tenant(Tenants.get_tenant!(scope.tenant_id))

    assert {:error, :tenant_inactive} =
             Usage.record_event(
               scope,
               %{event_type: "chat.message", source: "chat", message_count: 1}
             )
  end
end
