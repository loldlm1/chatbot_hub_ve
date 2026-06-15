defmodule AgenticAssistantPlatformVeWeb.Api.V1.Integrations.CatalogControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVe.Integrations.Event
  alias AgenticAssistantPlatformVe.Integrations.Workers.EventWorker
  alias AgenticAssistantPlatformVe.Repo

  test "accepts authenticated product updated events and enqueues one worker", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: raw_token} = integration_key_fixture(scope)
    connection_setting_fixture(scope, provider: "custom", source_store_id: "store_ve_1")

    conn =
      conn
      |> put_event_headers(raw_token, "product-updated-1")
      |> post(~p"/api/v1/integrations/catalog/product-updated", valid_payload())

    assert %{
             "event" => %{
               "id" => public_id,
               "event_type" => "catalog.product_updated",
               "status" => "accepted",
               "duplicate" => false
             }
           } = json_response(conn, 202)

    assert public_id =~ "int_evt_"
    assert Repo.get_by!(Event, public_id: public_id).metadata == %{"reason" => "admin_update"}

    assert [
             %Oban.Job{
               worker: worker,
               args: %{"tenant_id" => tenant_id, "integration_event_id" => _event_id}
             }
           ] = Repo.all(Oban.Job)

    assert worker == inspect(EventWorker)
    assert tenant_id == scope.tenant_id
    refute response(conn, 202) =~ raw_token
  end

  test "duplicate idempotency keys return accepted duplicate and do not enqueue again", %{
    conn: conn
  } do
    scope = scope_fixture()
    %{raw_token: raw_token} = integration_key_fixture(scope)
    connection_setting_fixture(scope, provider: "custom", source_store_id: "store_ve_1")

    idempotency_key = "product-updated-duplicate"

    first_conn =
      conn
      |> put_event_headers(raw_token, idempotency_key)
      |> post(~p"/api/v1/integrations/catalog/product-updated", valid_payload())

    assert json_response(first_conn, 202)["event"]["duplicate"] == false

    duplicate_conn =
      build_conn()
      |> put_event_headers(raw_token, idempotency_key)
      |> post(~p"/api/v1/integrations/catalog/product-updated", valid_payload())

    assert json_response(duplicate_conn, 202)["event"]["duplicate"] == true
    assert Repo.aggregate(Event, :count) == 1
    assert Repo.aggregate(Oban.Job, :count) == 1
  end

  test "rejects invalid payloads and missing idempotency", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: raw_token} = integration_key_fixture(scope)
    connection_setting_fixture(scope, provider: "custom", source_store_id: "store_ve_1")

    missing_idempotency_conn =
      conn
      |> put_req_header("authorization", "Bearer #{raw_token}")
      |> put_req_header(
        "x-agentic-assistant-platform-timestamp",
        DateTime.utc_now(:second) |> DateTime.to_iso8601()
      )
      |> post(~p"/api/v1/integrations/catalog/product-updated", valid_payload())

    assert json_response(missing_idempotency_conn, 400)["error"]["code"] ==
             "missing_idempotency_key"

    wrong_event_conn =
      build_conn()
      |> put_event_headers(raw_token, "wrong-event-type")
      |> post(
        ~p"/api/v1/integrations/catalog/product-updated",
        valid_payload(%{"event_type" => "catalog.product_deleted"})
      )

    assert json_response(wrong_event_conn, 422)["error"]["code"] == "invalid_event"

    missing_external_id_conn =
      build_conn()
      |> put_event_headers(raw_token, "missing-external-id")
      |> post(
        ~p"/api/v1/integrations/catalog/product-updated",
        valid_payload(%{"external_id" => ""})
      )

    assert json_response(missing_external_id_conn, 422)["error"]["code"] ==
             "missing_external_id"

    missing_occurred_at_conn =
      build_conn()
      |> put_event_headers(raw_token, "missing-occurred-at")
      |> post(
        ~p"/api/v1/integrations/catalog/product-updated",
        Map.delete(valid_payload(), "occurred_at")
      )

    assert json_response(missing_occurred_at_conn, 422)["error"]["code"] == "invalid_event"
  end

  test "rejects wrong token type, insufficient scope, revoked token, and unknown connection", %{
    conn: conn
  } do
    scope = scope_fixture()
    %{raw_token: widget_token} = widget_key_fixture(scope)

    %{raw_token: read_token} =
      integration_key_fixture(scope, scopes: ["integration:catalog:read"])

    %{api_key: revoked_key, raw_token: revoked_token} = integration_key_fixture(scope)

    assert {:ok, _revoked_key} =
             AgenticAssistantPlatformVe.ApiKeys.revoke_key(scope, revoked_key.id)

    assert conn
           |> put_event_headers(widget_token, "wrong-token-type")
           |> post(~p"/api/v1/integrations/catalog/product-updated", valid_payload())
           |> json_response(401)
           |> get_in(["error", "code"]) == "unauthorized"

    assert build_conn()
           |> put_event_headers(read_token, "missing-scope")
           |> post(~p"/api/v1/integrations/catalog/product-updated", valid_payload())
           |> json_response(403)
           |> get_in(["error", "code"]) == "insufficient_scope"

    assert build_conn()
           |> put_event_headers(revoked_token, "revoked")
           |> post(~p"/api/v1/integrations/catalog/product-updated", valid_payload())
           |> json_response(401)
           |> get_in(["error", "code"]) == "unauthorized"

    %{raw_token: raw_token} = integration_key_fixture(scope)

    assert build_conn()
           |> put_event_headers(raw_token, "unknown-connection")
           |> post(~p"/api/v1/integrations/catalog/product-updated", valid_payload())
           |> json_response(422)
           |> get_in(["error", "code"]) == "connection_not_found"
  end

  test "accepts sync-request without product external id", %{conn: conn} do
    scope = scope_fixture()
    %{raw_token: raw_token} = integration_key_fixture(scope)
    connection_setting_fixture(scope, provider: "custom", source_store_id: "store_ve_1")

    payload =
      valid_payload(%{
        "event_type" => "catalog.sync_request",
        "external_id" => nil,
        "sku" => nil
      })

    conn =
      conn
      |> put_event_headers(raw_token, "sync-request-1")
      |> post(~p"/api/v1/integrations/catalog/sync-request", payload)

    assert json_response(conn, 202)["event"]["event_type"] == "catalog.sync_request"
  end

  defp put_event_headers(conn, token, idempotency_key) do
    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("x-idempotency-key", idempotency_key)
    |> put_req_header(
      "x-agentic-assistant-platform-timestamp",
      DateTime.utc_now(:second) |> DateTime.to_iso8601()
    )
  end

  defp valid_payload(attrs \\ %{}) do
    Map.merge(
      %{
        "event_type" => "catalog.product_updated",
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
