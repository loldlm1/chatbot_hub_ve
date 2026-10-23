defmodule AgenticAssistantPlatformVeWeb.Admin.CatalogRagJobsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG

  test "catalog and product detail are tenant scoped and read-only", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    other_scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    other_setting = connection_setting_fixture(other_scope)

    visible_product =
      ecommerce_product(
        name: "Visible Product",
        currency: "VES",
        price_min: "1310.40",
        price_max: "1310.40",
        reference_currency: "USD",
        reference_price_min: "12.00",
        reference_price_max: "12.00",
        exchange_rate: "109.20",
        exchange_rate_updated_at: ~U[2026-05-07 00:00:00Z],
        price_updated_at: ~U[2026-05-07 00:00:00Z]
      )

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(scope, setting, visible_product, enqueue_chunk_index?: false)

    {:ok, {:inserted, _other_product}} =
      Catalog.upsert_product(
        other_scope,
        other_setting,
        ecommerce_product(name: "Hidden Product"),
        enqueue_chunk_index?: false
      )

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/knowledge/catalog")

    assert html =~ "Visible Product"
    assert html =~ "VES 1310.40"
    assert html =~ "USD 12.00"
    assert html =~ "VES 109.20 / USD 1"
    refute html =~ "Hidden Product"

    render_change(view, "filter", %{
      "filters" => %{"search" => "Visible", "catalog_status" => "active"}
    })

    assert_patch(
      view,
      ~p"/admin/tenants/#{scope.tenant_id}/knowledge/catalog?#{%{catalog_status: "active", search: "Visible"}}"
    )

    assert render(view) =~ "Visible Product"

    render_change(view, "filter", %{
      "filters" => %{"search" => "Missing", "catalog_status" => "active"}
    })

    assert_patch(
      view,
      ~p"/admin/tenants/#{scope.tenant_id}/knowledge/catalog?#{%{catalog_status: "active", search: "Missing"}}"
    )

    filtered_html = render(view)
    assert filtered_html =~ "No matching products"
    refute filtered_html =~ "Visible Product"

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/knowledge/catalog/#{product.id}")

    assert html =~ "Source status"
    assert html =~ "Price reference"
    assert html =~ "Reference price"
    assert html =~ "Exchange rate"
    assert html =~ "2026-05-07T00:00:00Z"
    refute html =~ "Save"
  end

  test "rag status can enqueue product and tenant reindex for mutating operators", %{conn: conn} do
    operator = operator_fixture()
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
      |> live(~p"/admin/tenants/#{scope.tenant_id}/knowledge/rag")

    assert html =~ "Embedding status"

    assert render_submit(view, "reindex_product", %{"reindex" => %{"product_id" => product.id}}) =~
             "Product reindex job enqueued"

    assert render_click(view, "reindex_tenant") =~ "product reindex jobs enqueued"
  end

  test "tenant analytics do not render chat message content", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()

    {:ok, session} =
      AgenticAssistantPlatformVe.Chat.start_session(scope, origin: "https://store.example.com")

    {:ok, _message} =
      AgenticAssistantPlatformVe.Chat.append_user_message(
        scope,
        session,
        "private customer message"
      )

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/llm-operations")

    assert html =~ "LLM operations"
    assert html =~ "Actual provider sends"
    refute html =~ "private customer message"
  end

  test "tenant analytics exclude integration payload details and raw tokens", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    raw_token = "test-activity-integration-token"
    %{api_key: api_key} = integration_key_fixture(scope)
    connection_setting_fixture(scope, source_store_id: "store_ve_1")

    assert {:ok, %{event: event}} =
             AgenticAssistantPlatformVe.Integrations.accept_event(scope, api_key, %{
               "event_type" => "catalog.product_updated",
               "idempotency_key" => "activity-event-1",
               "source" => "custom",
               "source_store_id" => "store_ve_1",
               "external_id" => "prod_123",
               "occurred_at" => "2026-05-11T13:00:00Z",
               "metadata" => %{"note" => "safe"}
             })

    assert {:ok, _event} = AgenticAssistantPlatformVe.Integrations.mark_processing(scope, event)

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/llm-operations")

    assert html =~ "Actual provider sends"
    refute html =~ "catalog.product_updated"
    refute html =~ "prod_123"
    refute html =~ raw_token
    refute html =~ "activity-event-1"
  end

  test "jobs page renders read-only queue state without raw args", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()

    setting =
      connection_setting_fixture(scope, settings: %{"runtime_env_var" => "MISSING_TEST_TOKEN"})

    assert {:ok, _job} =
             AgenticAssistantPlatformVe.AdminOperations.enqueue_catalog_sync(scope, setting.id)

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/system/jobs")

    assert html =~ "Oban jobs"
    assert html =~ "catalog"
    assert html =~ "Read-only queue and failure summary"
    refute has_element?(view, "section form")
    refute has_element?(view, "section button")
    refute has_element?(view, "section a")
    refute html =~ "MISSING_TEST_TOKEN"
  end
end
