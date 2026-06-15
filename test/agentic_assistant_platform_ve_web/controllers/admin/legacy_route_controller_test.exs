defmodule AgenticAssistantPlatformVeWeb.Admin.LegacyRouteControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  test "legacy global routes redirect to canonical destinations with allowlisted filters", %{
    conn: conn
  } do
    operator = operator_fixture()

    conn =
      conn
      |> log_in_operator(operator)
      |> get(~p"/admin/openrouter-models?status=validation_failed&return_to=https://evil.test")

    assert redirected_to(conn, 302) == ~p"/admin/runtime/models?status=validation_failed"

    conn =
      build_conn()
      |> log_in_operator(operator)
      |> get(~p"/admin/jobs?next=//evil.test")

    assert redirected_to(conn, 302) == ~p"/admin/system/jobs"
  end

  test "legacy tenant routes preserve ids and reject open redirect params", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture()

    conn =
      conn
      |> log_in_operator(operator)
      |> get(
        ~p"/admin/tenants/#{tenant.id}/activity?from=2026-06-01&outcome=failed&return_to=https://evil.test&next=//evil.test"
      )

    location = redirected_to(conn, 302)
    assert location =~ ~p"/admin/tenants/#{tenant.id}/llm-operations"

    assert URI.decode_query(URI.parse(location).query) == %{
             "from" => "2026-06-01",
             "outcome" => "failed"
           }

    redirects = [
      {~p"/admin/tenants/#{tenant.id}/chat-sessions/session_public?model=fake:test&redirect=https://evil.test",
       ~p"/admin/tenants/#{tenant.id}/conversations/session_public?model=fake%3Atest"},
      {~p"/admin/tenants/#{tenant.id}/chat-turns/turn_public",
       ~p"/admin/tenants/#{tenant.id}/turns/turn_public"},
      {~p"/admin/tenants/#{tenant.id}/llm-attempts/123",
       ~p"/admin/tenants/#{tenant.id}/attempts/123"},
      {~p"/admin/tenants/#{tenant.id}/catalog",
       ~p"/admin/tenants/#{tenant.id}/knowledge/catalog"},
      {~p"/admin/tenants/#{tenant.id}/catalog/456",
       ~p"/admin/tenants/#{tenant.id}/knowledge/catalog/456"},
      {~p"/admin/tenants/#{tenant.id}/rag", ~p"/admin/tenants/#{tenant.id}/knowledge/rag"},
      {~p"/admin/tenants/#{tenant.id}/connections",
       ~p"/admin/tenants/#{tenant.id}/integrations/connections"},
      {~p"/admin/tenants/#{tenant.id}/sync-runs",
       ~p"/admin/tenants/#{tenant.id}/integrations/sync-runs"},
      {~p"/admin/tenants/#{tenant.id}/api-keys",
       ~p"/admin/tenants/#{tenant.id}/settings/api-keys"}
    ]

    for {legacy_path, canonical_path} <- redirects do
      conn =
        build_conn()
        |> log_in_operator(operator)
        |> get(legacy_path)

      assert redirected_to(conn, 302) == canonical_path
    end
  end
end
