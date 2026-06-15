defmodule AgenticAssistantPlatformVe.IntegrationsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Integrations
  alias AgenticAssistantPlatformVe.Integrations.Event

  describe "accept_event/3" do
    test "persists sanitized product catalog events by token tenant and idempotency key" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      %{api_key: api_key} = integration_key_fixture(scope)

      setting =
        connection_setting_fixture(scope,
          provider: "custom",
          source_store_id: "store_ve_1"
        )

      _other_setting =
        connection_setting_fixture(other_scope,
          provider: "custom",
          source_store_id: "store_ve_1"
        )

      attrs = valid_event_attrs()

      assert {:ok, %{event: %Event{} = event, duplicate?: false}} =
               Integrations.accept_event(scope, api_key, attrs)

      assert event.tenant_id == scope.tenant_id
      assert event.api_key_id == api_key.id
      assert event.connection_setting_id == setting.id
      assert event.public_id =~ "int_evt_"
      assert event.event_type == "catalog.product_updated"
      assert event.status == "accepted"
      assert event.external_id == "prod_123"
      assert event.metadata == %{"reason" => "admin_update"}

      assert {:ok, %{event: duplicate, duplicate?: true}} =
               Integrations.accept_event(scope, api_key, attrs)

      assert duplicate.id == event.id
    end

    test "rejects unsafe metadata and product events without external ids" do
      scope = scope_fixture()
      %{api_key: api_key} = integration_key_fixture(scope)
      connection_setting_fixture(scope, provider: "custom", source_store_id: "store_ve_1")

      assert {:error, changeset} =
               Integrations.accept_event(
                 scope,
                 api_key,
                 valid_event_attrs(%{"metadata" => %{"token" => "secret"}})
               )

      assert "must not contain raw credentials or secrets" in errors_on(changeset).metadata

      assert {:error, changeset} =
               Integrations.accept_event(
                 scope,
                 api_key,
                 valid_event_attrs(%{"external_id" => ""})
               )

      assert "is required for product catalog events" in errors_on(changeset).external_id
    end

    test "returns typed safe errors for unknown or disabled source references" do
      scope = scope_fixture()
      %{api_key: api_key} = integration_key_fixture(scope)

      assert {:error, :connection_not_found} =
               Integrations.accept_event(scope, api_key, valid_event_attrs())

      setting =
        connection_setting_fixture(scope,
          provider: "custom",
          source_store_id: "store_ve_1"
        )

      assert {:ok, _disabled} =
               AgenticAssistantPlatformVe.Ecommerce.disable_connection_setting(scope, setting.id)

      assert {:error, :connection_not_found} =
               Integrations.accept_event(
                 scope,
                 api_key,
                 valid_event_attrs(%{"idempotency_key" => "event_disabled"})
               )
    end

    test "state transitions are tenant scoped" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      %{api_key: api_key} = integration_key_fixture(scope)
      connection_setting_fixture(scope, provider: "custom", source_store_id: "store_ve_1")

      assert {:ok, %{event: event}} =
               Integrations.accept_event(scope, api_key, valid_event_attrs())

      assert {:error, :not_found} = Integrations.mark_processing(other_scope, event)
      assert {:ok, processing} = Integrations.mark_processing(scope, event)
      assert processing.status == "processing"

      assert {:ok, processed} =
               Integrations.mark_processed(scope, processing, %{catalog_action: "updated"})

      assert processed.status == "processed"
      assert processed.processed_at
      assert processed.metadata["catalog_action"] == "updated"
    end
  end

  defp valid_event_attrs(attrs \\ %{}) do
    Map.merge(
      %{
        "event_type" => "catalog.product_updated",
        "idempotency_key" => "event_#{System.unique_integer([:positive])}",
        "source" => "custom",
        "source_store_id" => "store_ve_1",
        "external_id" => "prod_123",
        "sku" => "SKU-123",
        "occurred_at" => "2026-05-11T13:00:00Z",
        "metadata" => %{"reason" => "admin_update"}
      },
      attrs
    )
  end
end
