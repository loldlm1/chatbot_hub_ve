defmodule AgenticAssistantPlatformVe.AdminOperations.OperationsOverviewTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters

  test "retired recovery filters fail explicitly instead of changing nothing" do
    assert {:error, _, %{recovery: _}} = Filters.parse(%{"recovery" => "recovered"})
  end

  test "empty and health-filtered native dashboards keep unavailable costs and real queue evidence" do
    scope_fixture()
    filters = Filters.default()
    result = OperationsOverview.load(filters, [])
    assert result.overall_health == :unknown
    assert result.analytics.summary.dispatch_count == 0
    assert is_nil(result.analytics.summary.provider_actual_cost_micros)
    assert result.queue_state.counts == []
    assert result.tenant_count == 1
    empty = OperationsOverview.load(%{filters | health: "healthy"}, [])
    assert empty.tenants == []
    assert empty.analytics.summary.dispatch_count == 0
  end
end
