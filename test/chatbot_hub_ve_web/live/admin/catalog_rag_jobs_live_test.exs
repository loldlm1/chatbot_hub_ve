defmodule ChatbotHubVeWeb.Admin.CatalogRagJobsLiveTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.RAG

  test "catalog and product detail are tenant scoped and read-only", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    other_scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    other_setting = connection_setting_fixture(other_scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(scope, setting, ecommerce_product(name: "Visible Product"),
        enqueue_chunk_index?: false
      )

    {:ok, {:inserted, _other_product}} =
      Catalog.upsert_product(
        other_scope,
        other_setting,
        ecommerce_product(name: "Hidden Product"),
        enqueue_chunk_index?: false
      )

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/catalog")

    assert html =~ "Visible Product"
    refute html =~ "Hidden Product"

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/catalog/#{product.id}")

    assert html =~ "Source status"
    refute html =~ "Save"
  end

  test "rag status can enqueue product and tenant reindex for mutating operators", %{conn: conn} do
    operator = admin_operator_fixture()
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(scope, setting, ecommerce_product(name: "RAG Product"),
        enqueue_chunk_index?: false
      )

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, product)

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/rag")

    assert html =~ "Embedding status"

    assert render_submit(view, "reindex_product", %{"reindex" => %{"product_id" => product.id}}) =~
             "Product reindex job enqueued"

    assert render_click(view, "reindex_tenant") =~ "product reindex jobs enqueued"
  end

  test "activity summary does not render chat message content", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()

    {:ok, session} = ChatbotHubVe.Chat.start_session(scope, origin: "https://store.example.com")

    {:ok, _message} =
      ChatbotHubVe.Chat.append_user_message(scope, session, "private customer message")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/activity")

    assert html =~ "Activity summary"
    assert html =~ "Messages"
    refute html =~ "private customer message"
  end

  test "jobs page renders read-only queue state without raw args", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()

    setting =
      connection_setting_fixture(scope, settings: %{"runtime_env_var" => "MISSING_TEST_TOKEN"})

    assert {:ok, _job} = ChatbotHubVe.AdminOperations.enqueue_catalog_sync(scope, setting.id)

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/jobs")

    assert html =~ "Oban jobs"
    assert html =~ "catalog"
    refute html =~ "MISSING_TEST_TOKEN"
  end
end
