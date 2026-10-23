defmodule AgenticAssistantPlatformVe.UsageTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Usage
  alias AgenticAssistantPlatformVe.Usage.Event
  alias AgenticAssistantPlatformVe.Usage.Pricing

  test "record_event/2 stores safe tenant-scoped usage metadata" do
    scope = scope_fixture()

    assert {:ok, %Event{} = event} =
             Usage.record_event(scope, %{
               event_type: "llm.attempt",
               source: "llm",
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
               event_type: "llm.attempt",
               source: "llm",
               occurred_at: occurred_at,
               provider: "openrouter",
               model: "openrouter/free",
               llm_attempt_count: 1,
               input_tokens: 10,
               output_tokens: 5,
               estimated_cost_micros: 0,
               provider_actual_cost_micros: 7
             })

    assert {:ok, _event} =
             Usage.record_event(scope, %{
               event_type: "llm.attempt",
               source: "llm",
               occurred_at: occurred_at,
               provider: "openrouter",
               model: "openrouter/free",
               llm_attempt_count: 1,
               input_tokens: 20,
               output_tokens: 15,
               estimated_cost_micros: 0,
               provider_actual_cost_micros: 11
             })

    assert {:ok, _event} =
             Usage.record_event(other_scope, %{
               event_type: "llm.attempt",
               source: "llm",
               occurred_at: occurred_at,
               provider: "openrouter",
               model: "openrouter/free",
               llm_attempt_count: 1
             })

    assert {:ok, 1} = Usage.rollup_tenant_date(scope, today)
    assert [rollup] = Usage.list_daily_rollups(scope, date: today)

    assert rollup.event_count == 2
    assert rollup.llm_attempt_count == 2
    assert rollup.input_tokens == 30
    assert rollup.output_tokens == 20
    assert rollup.provider_actual_cost_micros == 18

    assert Usage.list_daily_rollups(other_scope, date: today) == []
  end

  test "calculator uses explicit editable observations and margin benefit math" do
    calculator =
      Usage.calculator(%{
        "mean_input_tokens" => "2000",
        "mean_output_tokens" => "500",
        "input_price_per_million" => "0.35000",
        "output_price_per_million" => "0.75000",
        "total_messages" => "5000",
        "margin_benefit_percent" => "50",
        "starter_monthly_price" => "150.00",
        "growth_monthly_price" => "300.00",
        "pro_monthly_price" => "500.00"
      })

    assert calculator.result.expected_input_tokens == 10_000_000
    assert calculator.result.expected_output_tokens == 2_500_000
    assert calculator.result.expected_provider_cost_micros == 5_375_000
    assert calculator.result.sell_price_micros == 8_062_500
    assert calculator.result.expected_benefit_micros == 2_687_500
  end

  test "pricing scenarios resolve active route prices for future snapshots" do
    assert {:ok, scenario} =
             Usage.create_pricing_scenario(%{
               name: "QA Scenario #{System.unique_integer([:positive])}",
               provider: "qa-provider",
               model: "qa-model",
               currency: "USD",
               input_micros_per_million: 100_000,
               output_micros_per_million: 200_000,
               margin_benefit_percent: 50,
               active: true
             })

    assert scenario.active

    pricing = Pricing.active_or_fallback("qa-provider", "qa-model")
    assert pricing["source"] == "scenario"
    assert pricing["input_micros_per_million"] == 100_000
    assert pricing["output_micros_per_million"] == 200_000

    estimate = Pricing.estimate("qa-provider", "qa-model", 1_000, 1_000)
    assert estimate.estimated_cost_micros == 300
  end
end
