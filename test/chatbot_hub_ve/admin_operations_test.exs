defmodule ChatbotHubVe.AdminOperationsTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.RAG

  test "tenant summaries are scoped and do not return message content" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    other_setting = connection_setting_fixture(other_scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(scope, setting, ecommerce_product(name: "Scoped Product"),
        enqueue_chunk_index?: false
      )

    {:ok, {:inserted, _other_product}} =
      Catalog.upsert_product(other_scope, other_setting, ecommerce_product(name: "Other Product"),
        enqueue_chunk_index?: false
      )

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, product)

    assert {:ok, session} =
             ChatbotHubVe.Chat.start_session(scope, origin: "https://store.example.com")

    assert {:ok, _message} =
             ChatbotHubVe.Chat.append_user_message(scope, session, "customer private text")

    summary = AdminOperations.tenant_summary(ChatbotHubVe.Tenants.get_tenant!(scope.tenant_id))

    assert summary.catalog_products["active"] == 1
    assert summary.rag_chunks["ready"] >= 1
    assert summary.chat_activity.messages == 1
    refute inspect(summary) =~ "customer private text"
  end

  test "job summary does not expose job args" do
    scope = scope_fixture()

    setting =
      connection_setting_fixture(scope, settings: %{"runtime_env_var" => "MISSING_TEST_TOKEN"})

    assert {:ok, _job} = AdminOperations.enqueue_catalog_sync(scope, setting.id)

    assert [%{queue: "catalog", state: "available", count: 1}] = AdminOperations.job_counts()
    assert AdminOperations.recent_failed_jobs() == []
  end

  test "activity summary exposes safe durable turn diagnostics only" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "private customer turn",
               client_turn_id: "widget_turn_admin_123"
             )

    summary = AdminOperations.activity_summary(scope)

    assert summary.turns["queued"] == 1
    assert [%{id: public_id, status: "queued"}] = summary.recent_chat_turns
    assert public_id == turn.public_id
    refute inspect(summary.recent_chat_turns) =~ "private customer turn"
  end
end
