defmodule AgenticAssistantPlatformVeWeb.Admin.OperationsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo

  test "renders the explicit empty state for an authenticated operator", %{conn: conn} do
    operator = operator_fixture()

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin")

    assert html =~ "Operations overview"
    assert html =~ "No operational data yet"
  end

  test "prioritizes critical tenants and exposes only canonical investigation links", %{
    conn: conn
  } do
    operator = operator_fixture()
    scope = scope_fixture(name: "Critical Browser Tenant")
    {session, attempt} = failed_attempt_fixture(scope, "LIVEVIEW_PRIVATE_MESSAGE")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin")

    assert html =~ "Immediate investigation is required"
    assert html =~ "Priority alerts"
    assert html =~ "Unrecovered LLM failures"
    assert html =~ "Critical Browser Tenant"
    assert html =~ ~p"/admin/tenants/#{scope.tenant_id}/llm-operations"
    assert html =~ ~p"/admin/tenants/#{scope.tenant_id}/attempts/#{attempt.id}"
    assert html =~ ~p"/admin/tenants/#{scope.tenant_id}/conversations/#{session.public_id}"
    assert has_element?(view, ~s([data-overall-health="critical"]))
    assert has_element?(view, ~s([data-tenant-id="#{scope.tenant_id}"]))

    assert has_element?(
             view,
             ~s([data-diagnosis-category="provider_timeout"][data-diagnosis-recovery="unrecovered"])
           )

    assert html =~ "Advisory only"
    assert html =~ "attempt.error_type"
    refute html =~ "LIVEVIEW_PRIVATE_MESSAGE"
    refute html =~ "LIVEVIEW_PRIVATE_PROVIDER_BODY"
  end

  test "loads URL filters and patches a canonical shareable filter state", %{conn: conn} do
    operator = operator_fixture()
    critical_scope = scope_fixture(name: "Critical Filter Tenant")
    healthy_scope = scope_fixture(name: "Healthy Filter Tenant")
    {_session, _attempt} = failed_attempt_fixture(critical_scope, "CRITICAL_FILTER_PRIVATE")
    {_session, _attempt} = succeeded_attempt_fixture(healthy_scope, "HEALTHY_FILTER_PRIVATE")

    today = Date.utc_today()

    critical_filters = %{
      Filters.default(today)
      | health: "critical",
        recovery: "unrecovered",
        tenant_id: critical_scope.tenant_id,
        custom_window?: true
    }

    critical_path = ~p"/admin?#{Filters.to_query_params(critical_filters)}"

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(critical_path)

    assert has_element?(view, ~s([data-tenant-id="#{critical_scope.tenant_id}"]))
    refute has_element?(view, ~s([data-tenant-id="#{healthy_scope.tenant_id}"]))

    healthy_filters = %{
      Filters.default(today)
      | health: "healthy",
        recovery: "no_failures",
        tenant_id: healthy_scope.tenant_id,
        custom_window?: true
    }

    render_change(view, "filter", %{
      "filters" => %{
        "from" => Date.to_iso8601(healthy_filters.date_from),
        "to" => Date.to_iso8601(healthy_filters.date_to),
        "health" => healthy_filters.health,
        "recovery" => healthy_filters.recovery,
        "tenant" => to_string(healthy_scope.tenant_id)
      }
    })

    assert_patch(view, ~p"/admin?#{Filters.to_query_params(healthy_filters)}")
    assert has_element?(view, ~s([data-tenant-id="#{healthy_scope.tenant_id}"]))
    refute has_element?(view, ~s([data-tenant-id="#{critical_scope.tenant_id}"]))
  end

  test "normalizes invalid URL values and distinguishes filtered-empty data", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture(name: "Healthy Empty Filter Tenant")
    {_session, _attempt} = succeeded_attempt_fixture(scope, "FILTER_EMPTY_PRIVATE")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin?from=invalid&health=unsafe&tenant=-1")

    assert html =~ "Some filters were normalized"
    assert html =~ "date from must be an ISO 8601 date"
    assert html =~ "health is not an allowed value"
    assert html =~ "tenant id must be a positive integer"

    filtered_path =
      ~p"/admin?#{Filters.to_query_params(%{Filters.default() | health: "critical"})}"

    {:ok, _view, filtered_html} =
      conn
      |> log_in_operator(operator)
      |> live(filtered_path)

    assert filtered_html =~ "No tenants match these filters"
    refute filtered_html =~ "No operational data yet"
  end

  test "redirects unauthenticated live access", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/admin/login"}}} = live(conn, ~p"/admin")
  end

  defp failed_attempt_fixture(scope, private_message) do
    {session, turn} = session_turn_fixture(scope, private_message)

    attempt =
      attempt_fixture(scope, session, turn, %{
        status: "failed",
        error_type: "timeout",
        error_message: "LIVEVIEW_PRIVATE_PROVIDER_BODY",
        input_tokens: 12,
        output_tokens: 0,
        estimated_cost_micros: 4,
        provider_actual_cost_micros: 4
      })

    {session, attempt}
  end

  defp succeeded_attempt_fixture(scope, private_message) do
    {session, turn} = session_turn_fixture(scope, private_message)

    attempt =
      attempt_fixture(scope, session, turn, %{
        status: "succeeded",
        input_tokens: 12,
        output_tokens: 4,
        estimated_cost_micros: 5,
        provider_actual_cost_micros: 5
      })

    {session, attempt}
  end

  defp session_turn_fixture(scope, private_message) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, private_message,
               client_turn_id: "operations-live-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    {session, turn}
  end

  defp attempt_fixture(scope, session, turn, attrs) do
    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: turn.user_message_id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: System.unique_integer([:positive]),
        input_hash: :crypto.hash(:sha256, "operations-live-#{inspect(attrs)}"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "answer", "route_id" => "openrouter:preferred"}
      })

    attempt
    |> Attempt.update_changeset(attrs)
    |> Repo.update!()
  end
end
