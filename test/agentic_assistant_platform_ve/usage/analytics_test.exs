defmodule AgenticAssistantPlatformVe.Usage.AnalyticsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Chat, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, TurnExecution, MemoryFixtures}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Router, Settlement, Dispatch}
  alias AgenticAssistantPlatformVe.Usage.Analytics
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  test "actual native sends retain missing coverage and do not invent phase or ordered recovery metrics" do
    MemoryFixtures.enable()
    scope = scope_fixture()
    MemoryFixtures.connect(scope)
    session = chat_session_fixture(scope)

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "PRIVATE-ANALYTICS",
        client_turn_id: "native-contract-regression",
        enqueue?: false
      )

    {:ok, run} = TurnExecution.enqueue(scope, turn)
    {:ok, lease} = Admission.claim({:tenant, scope.tenant_id}, run.id)

    for {usage, outcome} <- [
          {%{"input_tokens" => 0, "output_tokens" => 2}, :timeout},
          {%{}, :completed}
        ] do
      {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
      {:ok, _} = Router.start(permit, lease, "PRIVATE-PAYLOAD")
      {:ok, _} = Settlement.observe_usage(permit, usage)
      {:ok, _} = Settlement.close(permit, outcome)
    end

    at = DateTime.new!(Date.utc_today(), ~T[00:01:00.000000], "Etc/UTC")
    Repo.update_all(from(d in Dispatch, where: d.run_id == ^run.id), set: [sent_at: at])
    f = Filters.default()
    result = Analytics.tenant(scope, f)
    assert result.summary.dispatch_count == 2
    assert result.summary.failed_dispatches == 1
    assert result.summary.input_tokens == 0
    assert result.coverage.input_dispatches == 1
    assert result.coverage.cost_dispatches == 0
    assert is_nil(result.summary.provider_actual_cost_micros)
    assert [%{date: day}] = result.trends
    assert day == Date.utc_today()
    refute Map.has_key?(result.summary, :recovered_sessions)
    refute inspect(result) =~ "PRIVATE-"

    assert Analytics.tenant(scope_fixture(), %{f | tenant_id: scope.tenant_id}).summary.dispatch_count ==
             0

    assert Analytics.global(f, tenant_ids: []).summary.dispatch_count == 0
  end

  test "query filters enforce the 31 day window and fixed tenant scope" do
    assert {:error, _, _} = Filters.parse(%{"from" => "2020-01-01", "to" => "2026-01-01"})
    assert {:error, _, _} = Filters.parse(%{"phase" => "planner"})

    assert {:ok, f} =
             Filters.parse(%{"tenant" => "999", "profile" => "storefront"}, tenant_scope: 12)

    assert f.tenant_id == 12
    assert f.profile == "storefront"
    assert Filters.active?(f)
    f = Filters.default()

    assert_raise ArgumentError, fn ->
      Analytics.global(%{f | date_from: Date.add(f.date_to, -31)})
    end
  end
end
