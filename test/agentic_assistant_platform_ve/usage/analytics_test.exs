defmodule AgenticAssistantPlatformVe.Usage.AnalyticsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.ContextManifests
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Usage.Analytics
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  test "bounded analytics distinguish first-pass, recovery, fallback, time, and partial attribution" do
    scope = scope_fixture(name: "Analytics Tenant")
    other_scope = scope_fixture(name: "Other Analytics Tenant")

    {_turn, failed, _recovered} = recovered_turn_fixture(scope)
    {_turn, first_pass} = first_pass_turn_fixture(scope)
    {_turn, _other_attempt} = failed_turn_fixture(other_scope, "OTHER_TENANT_PRIVATE")

    assert {:ok, _manifest} =
             ContextManifests.create_for_attempt(scope, first_pass, %{
               "input_token_estimate" => 50,
               "source_tokens" => %{"agent_memory_summary" => 10, "workflow_state" => 40},
               "memory_snapshot" => %{"summary_version" => 1},
               "metadata" => %{
                 "prompt_window" => %{"hard_input_cap_tokens" => 100}
               },
               "layers" => []
             })

    filters = Filters.default()
    tenant_analytics = Analytics.tenant(scope, filters)

    assert tenant_analytics.contract == "llm_analytics_v1"
    assert tenant_analytics.scope == :tenant
    assert tenant_analytics.tenant_id == scope.tenant_id
    assert tenant_analytics.summary.turn_count == 2
    assert tenant_analytics.summary.attempt_count == 3
    assert tenant_analytics.summary.message_cohort_count == 2
    assert tenant_analytics.summary.first_pass_success_count == 1
    assert tenant_analytics.summary.first_pass_success_percent == Decimal.new("50.0")
    assert tenant_analytics.summary.recovered_success_count == 1
    assert tenant_analytics.summary.recovered_success_percent == Decimal.new("100.0")
    assert tenant_analytics.summary.terminal_failure_count == 0
    assert tenant_analytics.summary.fallback_attempt_count == 1
    assert tenant_analytics.summary.wall_p50_ms == 180
    assert tenant_analytics.summary.wall_p95_ms == 240
    assert tenant_analytics.summary.provider_p50_ms == 150
    assert tenant_analytics.summary.provider_p95_ms == 210
    assert tenant_analytics.summary.provider_actual_cost_micros == Decimal.new(25)
    assert tenant_analytics.summary.prompt_budget_utilization_percent == Decimal.new("50.0")
    assert tenant_analytics.summary.memory_attributed_attempts == 1

    assert coverage(tenant_analytics, :prompt_budget).state == :partial
    assert coverage(tenant_analytics, :memory).state == :partial
    assert coverage(tenant_analytics, :provider_time).state == :complete

    assert Enum.any?(tenant_analytics.dimensions.routes, &(&1.label == "openrouter:fallback"))
    assert Enum.any?(tenant_analytics.dimensions.diagnoses, &(&1.label == "provider_timeout"))

    assert [%{attempt_id: attempt_id, recovered: true, diagnosis: diagnosis}] =
             tenant_analytics.recent_issues

    assert attempt_id == failed.id
    assert diagnosis.category == "provider_timeout"
    refute inspect(tenant_analytics) =~ "OTHER_TENANT_PRIVATE"
    refute inspect(tenant_analytics) =~ "ANALYTICS_PRIVATE_PROVIDER_BODY"

    global = Analytics.global(filters)
    assert global.summary.attempt_count == 4
    assert Enum.any?(global.dimensions.tenants, &(&1.key == other_scope.tenant_id))
  end

  test "filters enforce a maximum window and tenant workspaces keep route scope" do
    today = ~D[2026-06-07]

    assert {:error, normalized, errors} =
             Filters.parse(%{"from" => "2026-01-01", "to" => "2026-06-07"}, today: today)

    assert errors.date_to == ["window cannot exceed 31 days"]
    assert normalized.date_from == ~D[2026-06-01]
    assert normalized.date_to == today

    assert {:ok, scoped} =
             Filters.parse(
               %{
                 "tenant" => "999999",
                 "phase" => "planner",
                 "model" => "openai/gpt-oss-120b",
                 "route" => "openrouter:preferred",
                 "outcome" => "failed",
                 "diagnosis" => "provider_timeout"
               },
               today: today,
               tenant_scope: 42
             )

    assert scoped.tenant_id == 42
    assert scoped.fixed_tenant?
    refute Map.has_key?(Filters.to_query_params(scoped), "tenant")
  end

  test "empty analytics provide unavailable coverage without fabricated values" do
    scope = scope_fixture()
    analytics = Analytics.tenant(scope, Filters.default())

    assert analytics.data_state == :empty
    assert analytics.summary.attempt_count == 0
    assert analytics.summary.first_pass_success_percent == nil
    assert analytics.summary.recovered_success_percent == nil
    assert Enum.all?(analytics.coverage, &(&1.state == :unavailable))
  end

  test "daily trends distinguish provider, workflow, recovery, visible turn, and retry economics failures" do
    today = Date.utc_today()
    scope = scope_fixture(name: "Analytics Failure Tenant")

    {visible_turn, visible_session} = turn_fixture(scope, "ANALYTICS_VISIBLE_FAILURE_PRIVATE")

    _provider_failed =
      attempt_fixture(scope, visible_session, visible_turn, 1, %{
        status: "failed",
        error_type: "provider_unavailable",
        latency_ms: 90,
        input_tokens: 10,
        output_tokens: 0,
        estimated_cost_micros: 4,
        provider_actual_cost_micros: nil,
        metadata: %{
          "workflow_phase" => "answer",
          "route_id" => "openrouter:provider",
          "failure_category" => "provider_unavailable"
        }
      })

    mark_turn_failed!(visible_turn)

    {gap_turn, gap_session} = turn_fixture(scope, "ANALYTICS_GAP_RECOVERY_PRIVATE")

    failed_gap =
      attempt_fixture(scope, gap_session, gap_turn, 1, %{
        status: "failed",
        error_type: "invalid_response",
        latency_ms: 110,
        input_tokens: 12,
        output_tokens: 0,
        estimated_cost_micros: 5,
        provider_actual_cost_micros: nil,
        metadata: %{
          "workflow_phase" => "final_answer",
          "route_id" => "openrouter:capability",
          "contract_failure" => "unsupported_grounding_claims",
          "failure_subcategory" => "unsupported_current_capability",
          "retry_economics" => "stop",
          "capability_gap_recoverable" => true
        }
      })

    _recovered_gap =
      attempt_fixture(scope, gap_session, gap_turn, 2, %{
        status: "succeeded",
        latency_ms: 130,
        input_tokens: 14,
        output_tokens: 5,
        estimated_cost_micros: 8,
        provider_actual_cost_micros: 6,
        metadata: %{
          "workflow_phase" => "final_answer",
          "route_id" => "openrouter:capability"
        }
      })

    analytics = Analytics.tenant(scope, Filters.default(today))
    row = Enum.find(analytics.trends, &(&1.date == today))

    assert row.provider_failures == 1
    assert row.workflow_failures == 1
    assert row.retry_economics_stops == 1
    assert row.recovered_capability_gaps == 1
    assert row.user_visible_turn_failures == 1

    issue = Enum.find(analytics.recent_issues, &(&1.attempt_id == failed_gap.id))
    assert issue.diagnosis.category == "capability_gap_routing"
  end

  test "analytics boundary rejects directly constructed unbounded filters" do
    filters = %{Filters.default() | date_from: ~D[2025-01-01], date_to: ~D[2026-06-07]}

    assert_raise ArgumentError, ~r/analytics window must contain 1 to 31 days/, fn ->
      Analytics.global(filters)
    end
  end

  defp recovered_turn_fixture(scope) do
    {turn, session} = turn_fixture(scope, "ANALYTICS_RECOVERY_PRIVATE")

    failed =
      attempt_fixture(scope, session, turn, 1, %{
        status: "failed",
        error_type: "timeout",
        error_message: "ANALYTICS_PRIVATE_PROVIDER_BODY",
        latency_ms: 240,
        input_tokens: 20,
        output_tokens: 0,
        estimated_cost_micros: 6,
        provider_actual_cost_micros: 5,
        metadata: %{
          "workflow_phase" => "answer",
          "route_id" => "openrouter:preferred",
          "provider_elapsed_ms" => 210,
          "failure_category" => "provider_timeout"
        }
      })

    recovered =
      attempt_fixture(scope, session, turn, 2, %{
        status: "succeeded",
        latency_ms: 180,
        input_tokens: 25,
        output_tokens: 8,
        estimated_cost_micros: 9,
        provider_actual_cost_micros: 8,
        metadata: %{
          "workflow_phase" => "answer",
          "route_id" => "openrouter:fallback",
          "ordered_route_index" => 1,
          "retry_policy" => "ordered_route_fallback",
          "provider_elapsed_ms" => 150
        }
      })

    {turn, failed, recovered}
  end

  defp first_pass_turn_fixture(scope) do
    {turn, session} = turn_fixture(scope, "ANALYTICS_FIRST_PASS_PRIVATE")

    attempt =
      attempt_fixture(scope, session, turn, 1, %{
        status: "succeeded",
        latency_ms: 120,
        input_tokens: 12,
        output_tokens: 4,
        estimated_cost_micros: 13,
        provider_actual_cost_micros: 12,
        metadata: %{
          "workflow_phase" => "planner",
          "route_id" => "openrouter:preferred",
          "provider_elapsed_ms" => 100
        }
      })

    {turn, attempt}
  end

  defp failed_turn_fixture(scope, private_message) do
    {turn, session} = turn_fixture(scope, private_message)

    attempt =
      attempt_fixture(scope, session, turn, 1, %{
        status: "failed",
        error_type: "provider_error",
        error_message: private_message,
        latency_ms: 300,
        input_tokens: 5,
        output_tokens: 0,
        estimated_cost_micros: 3,
        provider_actual_cost_micros: nil,
        metadata: %{
          "workflow_phase" => "answer",
          "route_id" => "other:route",
          "provider_elapsed_ms" => 250
        }
      })

    {turn, attempt}
  end

  defp turn_fixture(scope, private_message) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, private_message,
               client_turn_id: "analytics-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    {turn, session}
  end

  defp attempt_fixture(scope, session, turn, attempt_number, attrs) do
    metadata = Map.fetch!(attrs, :metadata)

    assert {:ok, started} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "analytics-model",
               attempt_number: attempt_number,
               input_hash:
                 :crypto.hash(
                   :sha256,
                   "analytics-#{turn.id}-#{attempt_number}-#{System.unique_integer()}"
                 ),
               input_message_count: 2,
               metadata: metadata
             })

    started
    |> Attempt.update_changeset(attrs)
    |> Repo.update!()
  end

  defp mark_turn_failed!(%Turn{} = turn) do
    now = DateTime.utc_now(:second)

    turn
    |> Turn.update_changeset(%{
      status: "failed",
      public_status: "failed",
      completed_at: now,
      error_type: "provider_unavailable"
    })
    |> Repo.update!()
  end

  defp coverage(analytics, key), do: Enum.find(analytics.coverage, &(&1.key == key))
end
