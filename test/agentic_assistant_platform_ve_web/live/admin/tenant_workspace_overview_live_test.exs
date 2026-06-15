defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.OverviewLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Widget

  test "renders read-only unknown readiness and links every workspace section", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Overview Tenant")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}")

    assert html =~ "Overview Tenant"
    assert html =~ "Operational readiness is not yet established"
    assert html =~ "Unknown means the system does not yet have enough evidence"
    assert has_element?(view, ~s([data-tenant-overall-health="unknown"]))

    for path <- [
          ~p"/admin/tenants/#{tenant.id}",
          ~p"/admin/tenants/#{tenant.id}/conversations",
          ~p"/admin/tenants/#{tenant.id}/llm-operations",
          ~p"/admin/tenants/#{tenant.id}/knowledge/catalog",
          ~p"/admin/tenants/#{tenant.id}/integrations/connections",
          ~p"/admin/tenants/#{tenant.id}/settings"
        ] do
      assert html =~ path
    end

    refute html =~ "Save tenant"
    refute html =~ "Save widget experience"
    refute html =~ "Widget token"
  end

  test "shows bounded issue health without leaking tenant content or other tenants", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Issue Tenant")
    scope = Tenants.scope_for_tenant(tenant)
    origin_fixture(scope)
    _widget_key = widget_key_fixture(scope)
    {:ok, _settings} = Widget.get_or_create_settings(scope)
    {session, attempt} = failed_attempt_fixture(scope, "OVERVIEW_LIVE_PRIVATE_MESSAGE")

    other_scope = scope_fixture(name: "Other Issue Tenant")

    {_other_session, other_attempt} =
      failed_attempt_fixture(other_scope, "OTHER_TENANT_PRIVATE_MESSAGE")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}")

    assert html =~ "One or more operational areas need review"
    assert html =~ "Failed LLM attempt"
    assert html =~ ~p"/admin/tenants/#{tenant.id}/attempts/#{attempt.id}"
    assert has_element?(view, ~s([data-health-area="configuration"] [data-status="healthy"]))
    assert has_element?(view, ~s([data-health-area="llm"] [data-status="attention"]))

    assert has_element?(
             view,
             ~s([data-diagnosis-category="provider_timeout"][data-diagnosis-recovery="unrecovered"])
           )

    assert html =~ "Advisory only"
    refute html =~ to_string(other_attempt.id)
    refute html =~ "OVERVIEW_LIVE_PRIVATE_MESSAGE"
    refute html =~ "OVERVIEW_LIVE_PRIVATE_PROVIDER_BODY"
    refute html =~ "OTHER_TENANT_PRIVATE_MESSAGE"
    assert session.public_id
  end

  test "editable configuration remains on settings", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Settings Tenant")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    assert html =~ "Tenant settings"
    assert html =~ "Widget experience"
    assert html =~ "Save tenant"
    assert html =~ "Save widget experience"
  end

  defp failed_attempt_fixture(scope, private_message) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, private_message,
               client_turn_id: "overview-live-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: turn.user_message_id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: System.unique_integer([:positive]),
        input_hash: :crypto.hash(:sha256, "overview-live-#{private_message}"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "answer"}
      })

    attempt =
      attempt
      |> Attempt.update_changeset(%{
        status: "failed",
        error_type: "timeout",
        error_message: "OVERVIEW_LIVE_PRIVATE_PROVIDER_BODY",
        input_tokens: 10,
        output_tokens: 0,
        estimated_cost_micros: 4
      })
      |> Repo.update!()

    {session, attempt}
  end
end
