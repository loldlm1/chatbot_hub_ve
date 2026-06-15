defmodule AgenticAssistantPlatformVe.Integrations.Workers.EventWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Catalog.Workers.ProductSyncWorker
  alias AgenticAssistantPlatformVe.Ecommerce.Error
  alias AgenticAssistantPlatformVe.Integrations
  alias AgenticAssistantPlatformVe.Integrations.Event
  alias AgenticAssistantPlatformVe.Integrations.Workers.EventWorker

  setup :verify_on_exit!

  test "product-updated fetches one product with the resolved credential and upserts it" do
    scope = scope_fixture()
    raw_token = "test-webhook-connection-token"

    setting =
      connection_setting_fixture(scope, raw_credential: raw_token, source_store_id: "store_ve_1")

    event = accepted_event!(scope, "catalog.product_updated", "prod_123")
    product = ecommerce_product(external_id: "prod_123", name: "Webhook Product")

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :get_product, fn connection,
                                                                               external_id,
                                                                               _opts ->
      assert connection.token == raw_token
      assert connection.metadata.connection_setting_id == setting.id
      assert external_id == "prod_123"
      {:ok, product}
    end)

    job = %Oban.Job{args: %{"tenant_id" => scope.tenant_id, "integration_event_id" => event.id}}

    assert :ok = EventWorker.perform(job)

    assert Repo.get!(Event, event.id).status == "processed"

    assert %ProductDocument{name: "Webhook Product"} =
             Catalog.get_product_by_external_id(scope, setting, "prod_123")

    refute inspect(job.args) =~ raw_token
  end

  test "product-updated source not found soft deletes local product and marks event ignored" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope, source_store_id: "store_ve_1")

    assert {:ok, {:inserted, product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(external_id: "prod_missing"),
               enqueue_chunk_index?: false
             )

    event = accepted_event!(scope, "catalog.product_updated", "prod_missing")

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :get_product, fn _connection,
                                                                               "prod_missing",
                                                                               _opts ->
      {:error, Error.not_found()}
    end)

    assert :ok =
             EventWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id, "integration_event_id" => event.id}
             })

    assert Repo.get!(Event, event.id).status == "ignored"
    assert Catalog.get_product(scope, product.id).catalog_status == "deleted"
  end

  test "product-deleted soft deletes local products idempotently" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope, source_store_id: "store_ve_1")

    assert {:ok, {:inserted, product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(external_id: "prod_deleted"),
               enqueue_chunk_index?: false
             )

    event = accepted_event!(scope, "catalog.product_deleted", "prod_deleted")

    assert :ok =
             EventWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id, "integration_event_id" => event.id}
             })

    assert Repo.get!(Event, event.id).status == "processed"
    assert Catalog.get_product(scope, product.id).catalog_status == "deleted"

    missing_event = accepted_event!(scope, "catalog.product_deleted", "already_missing")

    assert :ok =
             EventWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id, "integration_event_id" => missing_event.id}
             })

    assert Repo.get!(Event, missing_event.id).status == "ignored"
  end

  test "sync-request enqueues full product sync without source token in args" do
    scope = scope_fixture()

    setting =
      connection_setting_fixture(
        scope,
        raw_credential: "test-webhook-sync-token-value",
        source_store_id: "store_ve_1"
      )

    event = accepted_event!(scope, "catalog.sync_request", nil)

    assert :ok =
             EventWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id, "integration_event_id" => event.id}
             })

    assert Repo.get!(Event, event.id).status == "processed"

    assert [
             %Oban.Job{
               worker: worker,
               args: %{"tenant_id" => tenant_id, "connection_setting_id" => connection_setting_id}
             }
           ] = Repo.all(Oban.Job)

    assert worker == inspect(ProductSyncWorker)
    assert tenant_id == scope.tenant_id
    assert connection_setting_id == setting.id
    refute inspect(Repo.all(Oban.Job)) =~ "test-webhook-sync-token-value"
  end

  defp accepted_event!(scope, event_type, external_id) do
    %{api_key: api_key} = integration_key_fixture(scope)

    attrs = %{
      "event_type" => event_type,
      "idempotency_key" => "event_#{System.unique_integer([:positive])}",
      "source" => "custom",
      "source_store_id" => "store_ve_1",
      "external_id" => external_id,
      "occurred_at" => "2026-05-11T13:00:00Z",
      "metadata" => %{}
    }

    {:ok, %{event: event}} = Integrations.accept_event(scope, api_key, attrs)
    event
  end
end
