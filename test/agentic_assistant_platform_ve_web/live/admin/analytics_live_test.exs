defmodule AgenticAssistantPlatformVeWeb.Admin.AnalyticsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  test "global analytics render bounded summaries, dimensions, coverage, and shareable filters",
       %{
         conn: conn
       } do
    operator = operator_fixture()
    scope = scope_fixture(name: "Global Analytics Tenant")
    {_turn, attempt} = failed_turn_fixture(scope, "GLOBAL_ANALYTICS_PRIVATE")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/analytics")

    assert html =~ "Reliability summary"
    assert html =~ "First-pass success"
    assert html =~ "Recovered success"
    assert html =~ "Wall latency p50 / p95"
    assert html =~ "Provider latency p50 / p95"
    assert html =~ "Coverage and earliest reliable dates"
    assert html =~ "Workflow phases"
    assert html =~ "Provider timeout"
    assert html =~ ~p"/admin/tenants/#{scope.tenant_id}/attempts/#{attempt.id}"
    refute html =~ "GLOBAL_ANALYTICS_PRIVATE"
    assert has_element?(view, ~s([data-analytics-workspace="global"]))

    filters = %{Filters.default() | model: "analytics-live-model", custom_window?: true}

    render_change(view, "filter", %{
      "filters" => %{
        "from" => Date.to_iso8601(filters.date_from),
        "to" => Date.to_iso8601(filters.date_to),
        "model" => filters.model
      }
    })

    assert_patch(view, ~p"/admin/analytics?#{Filters.to_query_params(filters)}")
    assert has_element?(view, ~s(input[name="filters[model]"][value="analytics-live-model"]))
  end

  test "tenant LLM operations cannot be redirected to another tenant by query params", %{
    conn: conn
  } do
    operator = operator_fixture()
    scope = scope_fixture(name: "Scoped Analytics Tenant")
    other_scope = scope_fixture(name: "Other Scoped Analytics Tenant")
    {_turn, attempt} = failed_turn_fixture(scope, "SCOPED_ANALYTICS_PRIVATE")
    {_turn, _other_attempt} = failed_turn_fixture(other_scope, "OTHER_SCOPED_PRIVATE")

    path =
      ~p"/admin/tenants/#{scope.tenant_id}/llm-operations?tenant=#{other_scope.tenant_id}"

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(path)

    assert html =~ "LLM operations"
    assert html =~ "Scoped Analytics Tenant"
    assert html =~ "Tenant scope is fixed by this workspace"
    assert html =~ ~p"/admin/tenants/#{scope.tenant_id}/attempts/#{attempt.id}"
    refute html =~ "Other Scoped Analytics Tenant"
    refute html =~ "OTHER_SCOPED_PRIVATE"
    assert has_element?(view, ~s([data-analytics-workspace="tenant"]))
    refute has_element?(view, ~s(select[name="filters[tenant]"]))
  end

  test "empty tenant gives useful analytics coverage guidance", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture(name: "Empty Analytics Tenant")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/llm-operations")

    assert html =~ "No LLM analytics yet"
    assert html =~ "Process a widget turn with an LLM attempt"
  end

  defp failed_turn_fixture(scope, private_message) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, private_message,
               client_turn_id: "analytics-live-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    assert {:ok, started} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "analytics-live-model",
               attempt_number: 1,
               input_hash:
                 :crypto.hash(:sha256, "analytics-live-#{System.unique_integer([:positive])}"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => "answer",
                 "route_id" => "openrouter:preferred",
                 "provider_elapsed_ms" => 180,
                 "failure_category" => "provider_timeout"
               }
             })

    attempt =
      started
      |> Attempt.update_changeset(%{
        status: "failed",
        error_type: "timeout",
        error_message: private_message,
        latency_ms: 200,
        input_tokens: 20,
        output_tokens: 0,
        estimated_cost_micros: 5,
        provider_actual_cost_micros: 4
      })
      |> Repo.update!()

    {turn, attempt}
  end
end
