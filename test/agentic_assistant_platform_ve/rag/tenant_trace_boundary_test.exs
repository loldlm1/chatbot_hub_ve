defmodule AgenticAssistantPlatformVe.RAG.TenantTraceBoundaryTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Chat, RAG, Tenants}
  alias AgenticAssistantPlatformVe.RAG.{RetrievalScope, Traces}

  test "caller-built retrieval authority is rejected" do
    scope = scope_fixture()
    derived = RetrievalScope.from_tenant_scope(scope)
    assert {:error, :invalid_retrieval_scope} = RetrievalScope.from(derived)
    assert {:ok, ^derived} = RetrievalScope.from(scope)
  end

  test "trace provenance requires the exact session and tenant's derived query" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, first} = Chat.start_session(scope, %{origin: origin})
    {:ok, second} = Chat.start_session(scope, %{origin: origin})
    {:ok, %{message: input}} = Chat.append_user_message(scope, first, "Producto sintético")
    {:ok, context} = RAG.retrieve_products(scope, "Producto sintético", use_embeddings: false)
    assert {:error, :not_found} = Traces.create(scope, second, input, context)

    {:ok, foreign} =
      RAG.retrieve_products(scope_fixture(), "Producto sintético", use_embeddings: false)

    assert {:error, :forbidden} = Traces.create(scope, first, input, foreign)
    assert {:ok, trace} = Traces.create(scope, first, input, context)
    assert trace.chat_session_id == first.id and trace.user_message_id == input.id
    assert [^trace] = Traces.list_for_session(scope, first)
    assert [] = Traces.list_for_session(scope_fixture(), first)
  end

  test "a suspended tenant cannot use stale trace authority" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})
    {:ok, %{message: input}} = Chat.append_user_message(scope, session, "Producto sintético")
    {:ok, context} = RAG.retrieve_products(scope, "Producto sintético", use_embeddings: false)
    {:ok, _} = Tenants.disable_tenant(Tenants.get_tenant!(scope.tenant_id))
    assert {:error, :tenant_inactive} = Traces.create(scope, session, input, context)
    assert [] = Traces.list_for_session(scope, session)
  end

  test "retained live facts reject foreign query or product authority before token use" do
    own = scope_fixture()
    other = scope_fixture()
    own_setting = connection_setting_fixture(own)
    other_setting = connection_setting_fixture(other)

    {:ok, {:inserted, _}} =
      AgenticAssistantPlatformVe.Catalog.upsert_product(
        other,
        other_setting,
        ecommerce_product(external_id: "foreign_fixture", name: "Producto sintético")
      )

    {:ok, foreign} = RAG.retrieve_products(other, "Producto sintético", use_embeddings: false)
    {:ok, local} = RAG.retrieve_products(own, "Producto sintético", use_embeddings: false)
    assert length(foreign.results) == 1

    for context <- [foreign, %{foreign | query: local.query}] do
      assert {:error, :forbidden} =
               AgenticAssistantPlatformVe.RAG.LiveFacts.enrich(
                 own,
                 context,
                 own_setting,
                 "",
                 []
               )
    end
  end

  test "native provenance rejects a foreign session, stale generation and changed version" do
    scope = scope_fixture()
    {snapshot, context} = native_context(scope)
    foreign_session = chat_session_fixture(scope_fixture())
    own_other = chat_session_fixture(scope)

    for invalid <- [
          %{snapshot | session_public_id: foreign_session.public_id},
          %{snapshot | session_public_id: own_other.public_id},
          %{snapshot | attempt: snapshot.attempt + 1},
          %{snapshot | version: snapshot.version + 1}
        ] do
      assert {:error, _} = Traces.create_for_snapshot(scope, invalid, context)
    end

    assert Repo.aggregate(AgenticAssistantPlatformVe.RAG.RetrievalTrace, :count) == 0
    assert {:ok, _trace} = Traces.create_for_snapshot(scope, snapshot, context)
  end

  test "a usage insert failure rolls back native provenance in a real transaction" do
    alias Ecto.Adapters.SQL.Sandbox
    alias AgenticAssistantPlatformVe.RAG.RetrievalTrace
    before = Repo.aggregate(RetrievalTrace, :count)

    assert {:error, :retrieval_unavailable} =
             Sandbox.unboxed_run(Repo, fn ->
               Repo.transaction(fn ->
                 scope = scope_fixture()
                 {snapshot, context} = native_context(scope)
                 # Transaction-local fault using an existing mapped constraint. No trigger,
                 # global application mutation or persistent fixture data survives rollback.
                 Repo.query!("ALTER TABLE usage_events DROP CONSTRAINT usage_events_status_check")

                 Repo.query!(
                   "ALTER TABLE usage_events ADD CONSTRAINT usage_events_status_check CHECK (event_type <> 'rag.retrieval')"
                 )

                 case Traces.create_for_snapshot(scope, snapshot, context) do
                   {:error, :retrieval_unavailable} -> Repo.rollback(:retrieval_unavailable)
                   _ -> Repo.rollback(:unexpected_trace_acceptance)
                 end
               end)
             end)

    assert Repo.aggregate(RetrievalTrace, :count) == before
  end

  defp native_context(scope) do
    session = chat_session_fixture(scope)

    {:ok, turn, :created} =
      Chat.submit_turn(
        scope,
        session.public_id,
        session.origin,
        "trace_current_input",
        "Producto sintético"
      )

    {:ok, _, snapshot} = Chat.TurnLifecycle.claim(scope, turn.id)
    {:ok, context} = RAG.retrieve_products(scope, "Producto sintético", use_embeddings: false)
    {snapshot, context}
  end
end
