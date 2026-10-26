defmodule AgenticAssistantPlatformVe.UsageTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Usage
  alias AgenticAssistantPlatformVe.Usage.Event

  test "record_event/2 stores safe tenant-scoped usage metadata" do
    scope = scope_fixture()

    assert {:ok, %Event{} = event} =
             Usage.record_event(scope, %{
               event_type: "rag.retrieval",
               source: "rag",
               provider: "openrouter",
               model: "openrouter/free",
               input_tokens: 10,
               output_tokens: 5,
               metadata: %{
                 "safe" => "ok",
                 "token" => "aapv_wgt_secret",
                 "nested" => %{"password" => "secret", "status" => "ok"}
               }
             })

    assert event.tenant_id == scope.tenant_id
    assert event.metadata["safe"] == "ok"
    refute Map.has_key?(event.metadata, "token")
    refute Map.has_key?(event.metadata["nested"], "password")
    refute inspect(event) =~ "aapv_wgt_secret"
  end

  test "record_event/2 is idempotent by tenant and idempotency key" do
    scope = scope_fixture()

    attrs = %{
      event_type: "chat.message",
      source: "chat",
      idempotency_key: "message:1",
      message_count: 1
    }

    assert {:ok, first} = Usage.record_event(scope, attrs)
    assert {:ok, second} = Usage.record_event(scope, attrs)

    assert first.id == second.id
  end

  test "rollup_tenant_date/2 writes daily aggregates without crossing tenants" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    today = Date.utc_today()
    occurred_at = DateTime.new!(today, ~T[12:00:00], "Etc/UTC")

    assert {:ok, _event} =
             Usage.record_event(scope, %{
               event_type: "rag.retrieval",
               source: "rag",
               occurred_at: occurred_at,
               provider: "openrouter",
               model: "openrouter/free",
               retrieval_count: 1,
               input_tokens: 10,
               output_tokens: 5,
               estimated_cost_micros: 0,
               provider_actual_cost_micros: 7
             })

    assert {:ok, _event} =
             Usage.record_event(scope, %{
               event_type: "rag.retrieval",
               source: "rag",
               occurred_at: occurred_at,
               provider: "openrouter",
               model: "openrouter/free",
               retrieval_count: 1,
               input_tokens: 20,
               output_tokens: 15,
               estimated_cost_micros: 0,
               provider_actual_cost_micros: 11
             })

    assert {:ok, _event} =
             Usage.record_event(other_scope, %{
               event_type: "rag.retrieval",
               source: "rag",
               occurred_at: occurred_at,
               provider: "openrouter",
               model: "openrouter/free",
               retrieval_count: 1
             })

    assert {:ok, 1} = Usage.rollup_tenant_date(scope, today)
    assert [rollup] = Usage.list_daily_rollups(scope, date: today)

    assert rollup.event_count == 2
    assert rollup.retrieval_count == 2
    assert rollup.input_tokens == 30
    assert rollup.output_tokens == 20
    assert rollup.provider_actual_cost_micros == 18

    assert Usage.list_daily_rollups(other_scope, date: today) == []
  end
end
