defmodule AgenticAssistantPlatformVe.AdminOperations.OperationsOverviewTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts

  test "reports an explicit empty state and bounded coverage with no tenants" do
    today = Date.utc_today()

    assert %OperationsOverview{} =
             overview =
             AdminOperations.operations_overview(Filters.default(today),
               now: DateTime.utc_now(:second)
             )

    assert overview.data_state == :empty
    assert overview.overall_health == :unknown
    assert overview.affected_tenants == []
    assert overview.metrics.tenant_count == 0
    assert overview.window.days == 7
    assert overview.window.timezone == "UTC"
    assert overview.coverage.raw_content == :excluded
    assert overview.coverage.tokens.state == :empty
    assert Enum.any?(overview.dependencies, &(&1.key == :queue))
  end

  test "reports healthy stored activity with complete token and actual-cost coverage" do
    scope = scope_fixture(name: "Healthy Operations Tenant")
    {session, turn} = session_turn_fixture(scope, "HEALTHY_PRIVATE_MESSAGE")

    _attempt =
      attempt_fixture(scope, session, turn,
        status: "succeeded",
        input_tokens: 120,
        output_tokens: 30,
        estimated_cost_micros: 41,
        provider_actual_cost_micros: 37,
        metadata: %{
          "workflow_phase" => "answer",
          "private_payload" => "HEALTHY_PRIVATE_PAYLOAD"
        }
      )

    overview = AdminOperations.operations_overview(Filters.default())

    assert overview.data_state == :ready
    assert overview.overall_health == :healthy

    assert overview.metrics == %{
             overview.metrics
             | tenant_count: 1,
               healthy_tenant_count: 1,
               attempt_count: 1,
               succeeded_attempt_count: 1,
               input_tokens: 120,
               output_tokens: 30,
               estimated_cost_micros: 41,
               provider_actual_cost_micros: 37
           }

    assert [%{health: :healthy, recovery: :no_failures}] = overview.affected_tenants
    assert overview.coverage.tokens.state == :complete
    assert overview.coverage.provider_actual_cost.state == :complete
    assert [%{key: :healthy}] = overview.alerts
    refute inspect(overview) =~ "HEALTHY_PRIVATE_MESSAGE"
    refute inspect(overview) =~ "HEALTHY_PRIVATE_PAYLOAD"
  end

  test "ranks mixed tenant health and supports health, recovery, and tenant filters" do
    critical_scope = scope_fixture(name: "Critical Tenant")
    recovered_scope = scope_fixture(name: "Recovered Tenant")
    healthy_scope = scope_fixture(name: "Healthy Tenant")

    {critical_session, critical_turn} =
      session_turn_fixture(critical_scope, "CRITICAL_PRIVATE_MESSAGE")

    critical_attempt =
      attempt_fixture(critical_scope, critical_session, critical_turn,
        status: "failed",
        error_type: "timeout",
        error_message: "CRITICAL_PRIVATE_PROVIDER_BODY",
        input_tokens: 20,
        output_tokens: 0,
        estimated_cost_micros: 9,
        provider_actual_cost_micros: 8
      )

    {recovered_session, recovered_turn} =
      session_turn_fixture(recovered_scope, "RECOVERED_PRIVATE_MESSAGE")

    recovered_failure =
      attempt_fixture(recovered_scope, recovered_session, recovered_turn,
        status: "failed",
        error_type: "provider_error",
        input_tokens: 22,
        output_tokens: 0,
        estimated_cost_micros: 10,
        provider_actual_cost_micros: 9
      )

    _recovered_success =
      attempt_fixture(recovered_scope, recovered_session, recovered_turn,
        status: "succeeded",
        input_tokens: 24,
        output_tokens: 8,
        estimated_cost_micros: 15,
        provider_actual_cost_micros: 14
      )

    {healthy_session, healthy_turn} =
      session_turn_fixture(healthy_scope, "HEALTHY_MIXED_PRIVATE_MESSAGE")

    _healthy_attempt =
      attempt_fixture(healthy_scope, healthy_session, healthy_turn,
        status: "succeeded",
        input_tokens: 18,
        output_tokens: 6,
        estimated_cost_micros: 7,
        provider_actual_cost_micros: 7
      )

    overview = AdminOperations.operations_overview(Filters.default())

    assert overview.data_state == :mixed
    assert overview.overall_health == :critical
    assert overview.metrics.tenant_count == 3
    assert overview.metrics.critical_tenant_count == 1
    assert overview.metrics.attention_tenant_count == 1
    assert overview.metrics.healthy_tenant_count == 1
    assert overview.metrics.failed_attempt_count == 2
    assert overview.metrics.recovered_sessions == 1
    assert overview.metrics.unrecovered_sessions == 1

    assert [
             %{tenant_id: critical_id, health: :critical, recovery: :unrecovered},
             %{tenant_id: recovered_id, health: :attention, recovery: :recovered},
             %{tenant_id: healthy_id, health: :healthy, recovery: :no_failures}
           ] = overview.affected_tenants

    assert critical_id == critical_scope.tenant_id
    assert recovered_id == recovered_scope.tenant_id
    assert healthy_id == healthy_scope.tenant_id

    assert Enum.any?(
             overview.recent_events,
             &(&1.attempt_id == critical_attempt.id and not &1.recovered)
           )

    assert Enum.any?(
             overview.recent_events,
             &(&1.attempt_id == recovered_failure.id and &1.recovered)
           )

    assert Enum.any?(overview.alerts, &(&1.key == :unrecovered_failures))
    assert Enum.any?(overview.alerts, &(&1.key == :recovered_failures))
    refute inspect(overview) =~ "CRITICAL_PRIVATE_PROVIDER_BODY"
    refute inspect(overview) =~ "CRITICAL_PRIVATE_MESSAGE"

    critical_filters = %{Filters.default() | health: "critical"}
    critical_overview = AdminOperations.operations_overview(critical_filters)

    assert [%{tenant_id: critical_id}] = critical_overview.affected_tenants
    assert critical_id == critical_scope.tenant_id

    recovered_filters = %{Filters.default() | recovery: "recovered"}
    recovered_overview = AdminOperations.operations_overview(recovered_filters)

    assert [%{tenant_id: recovered_id}] = recovered_overview.affected_tenants
    assert recovered_id == recovered_scope.tenant_id

    tenant_filters = %{Filters.default() | tenant_id: healthy_scope.tenant_id}
    tenant_overview = AdminOperations.operations_overview(tenant_filters)

    assert [%{tenant_id: healthy_id}] = tenant_overview.affected_tenants
    assert healthy_id == healthy_scope.tenant_id
    assert tenant_overview.coverage.scope == :tenant
    assert tenant_overview.coverage.queue.tenant_filter_applied == false
  end

  test "distinguishes a filtered-empty result from globally empty data" do
    scope = scope_fixture(name: "Only Healthy Tenant")
    {session, turn} = session_turn_fixture(scope, "FILTERED_PRIVATE_MESSAGE")

    _attempt =
      attempt_fixture(scope, session, turn,
        status: "succeeded",
        input_tokens: 5,
        output_tokens: 3,
        estimated_cost_micros: 2,
        provider_actual_cost_micros: 2
      )

    overview =
      AdminOperations.operations_overview(%{Filters.default() | health: "critical"})

    assert overview.data_state == :filtered_empty
    assert overview.affected_tenants == []
    assert overview.metrics.tenant_count == 0
  end

  test "reports degraded dependencies even when no tenant activity exists" do
    original_rag = Application.fetch_env!(:agentic_assistant_platform_ve, :rag)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :rag, original_rag) end)

    degraded_bumblebee =
      original_rag
      |> Keyword.fetch!(:bumblebee)
      |> Keyword.put(:enabled, true)
      |> Keyword.put(:serving_name, {:local, __MODULE__.MissingEmbeddingServing})

    Application.put_env(
      :agentic_assistant_platform_ve,
      :rag,
      original_rag
      |> Keyword.put(:embedding_provider, :bumblebee)
      |> Keyword.put(:bumblebee, degraded_bumblebee)
    )

    overview = AdminOperations.operations_overview(Filters.default())

    assert overview.data_state == :degraded
    assert overview.overall_health == :critical
    assert overview.metrics.tenant_count == 0

    assert Enum.any?(
             overview.dependencies,
             &(&1.key == :embedding_runtime and &1.state == :degraded)
           )

    assert Enum.any?(overview.alerts, &(&1.key == :embedding_runtime))
  end

  describe "URL filters" do
    test "parse and serialize a bounded shareable filter state" do
      assert {:ok, filters} =
               Filters.parse(
                 %{
                   "from" => "2026-06-01",
                   "to" => "2026-06-07",
                   "health" => "critical",
                   "recovery" => "unrecovered",
                   "tenant" => "42"
                 },
                 today: ~D[2026-06-07]
               )

      assert filters.date_from == ~D[2026-06-01]
      assert filters.date_to == ~D[2026-06-07]
      assert filters.tenant_id == 42
      assert Filters.active?(filters)

      assert Filters.to_query_params(filters) == %{
               "from" => "2026-06-01",
               "to" => "2026-06-07",
               "health" => "critical",
               "recovery" => "unrecovered",
               "tenant" => "42"
             }
    end

    test "normalizes invalid values and overlong or reversed windows" do
      assert {:error, filters, errors} =
               Filters.parse(
                 %{
                   "from" => "not-a-date",
                   "to" => "2026-06-07",
                   "health" => "unsafe",
                   "recovery" => "unknown",
                   "tenant" => "-1"
                 },
                 today: ~D[2026-06-07]
               )

      assert filters.date_from == ~D[2026-06-01]
      assert filters.date_to == ~D[2026-06-07]
      assert filters.health == nil
      assert filters.recovery == nil
      assert filters.tenant_id == nil
      assert filters.custom_window?
      assert Map.keys(errors) |> Enum.sort() == [:date_from, :health, :recovery, :tenant_id]

      assert {:error, bounded, %{date_to: [_message]}} =
               Filters.parse(
                 %{"from" => "2026-04-01", "to" => "2026-06-07"},
                 today: ~D[2026-06-07]
               )

      assert bounded.date_from == ~D[2026-06-01]
      assert bounded.date_to == ~D[2026-06-07]

      assert {:error, reversed, %{date_to: [_message]}} =
               Filters.parse(
                 %{"from" => "2026-06-07", "to" => "2026-06-01"},
                 today: ~D[2026-06-07]
               )

      assert reversed.date_from == ~D[2026-06-01]
      assert reversed.date_to == ~D[2026-06-07]
    end
  end

  defp session_turn_fixture(scope, private_message) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, private_message,
               client_turn_id: "operations-overview-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    {session, turn}
  end

  defp attempt_fixture(scope, session, turn, attrs) do
    attrs = Map.new(attrs)

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: turn.user_message_id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: System.unique_integer([:positive]),
        input_hash: :crypto.hash(:sha256, "operations-overview-#{inspect(attrs)}"),
        input_message_count: 2,
        metadata: Map.get(attrs, :metadata, %{"workflow_phase" => "answer"})
      })

    attempt
    |> Attempt.update_changeset(Map.delete(attrs, :metadata))
    |> Ecto.Changeset.put_change(:metadata, Map.get(attrs, :metadata, attempt.metadata))
    |> Repo.update!()
  end
end
