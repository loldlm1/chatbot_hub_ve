defmodule AgenticAssistantPlatformVeWeb.AdminAuthTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVeWeb.AdminAuth
  alias AgenticAssistantPlatformVeWeb.Endpoint
  alias AgenticAssistantPlatformVeWeb.Router

  @protected_paths [
    "/admin",
    "/admin/analytics",
    "/admin/economics",
    "/admin/tenants",
    "/admin/tenants/1",
    "/admin/tenants/1/conversations",
    "/admin/tenants/1/settings",
    "/admin/tenants/1/settings/api-keys",
    "/admin/tenants/1/integrations/connections",
    "/admin/tenants/1/knowledge/catalog",
    "/admin/tenants/1/knowledge/catalog/1",
    "/admin/tenants/1/integrations/sync-runs",
    "/admin/tenants/1/knowledge/rag",
    "/admin/tenants/1/llm-operations",
    "/admin/tenants/1/conversations/aapv_session",
    "/admin/tenants/1/turns/aapv_turn",
    "/admin/tenants/1/attempts/1",
    "/admin/tenants/1/exports/sessions/aapv_session",
    "/admin/tenants/1/exports/turns/aapv_turn",
    "/admin/tenants/1/exports/attempts/1",
    "/admin/tenants/1/exports/analytics",
    "/admin/system/jobs",
    "/admin/runtime/models",
    "/admin/jobs",
    "/admin/openrouter-models",
    "/admin/tenants/1/activity",
    "/admin/tenants/1/api-keys",
    "/admin/tenants/1/connections",
    "/admin/tenants/1/catalog",
    "/admin/tenants/1/catalog/1",
    "/admin/tenants/1/sync-runs",
    "/admin/tenants/1/rag",
    "/admin/tenants/1/chat-sessions/aapv_session",
    "/admin/tenants/1/chat-turns/aapv_turn",
    "/admin/tenants/1/llm-attempts/1"
  ]

  test "every protected admin GET redirects an unauthenticated operator to login" do
    for path <- @protected_paths do
      conn = get(build_conn(), path)

      assert redirected_to(conn) == ~p"/admin/login",
             "expected #{path} to redirect to the admin login"
    end
  end

  test "an active owner can mount the dashboard" do
    operator = operator_fixture()

    {:ok, _view, html} =
      build_conn()
      |> log_in_operator(operator)
      |> live(~p"/admin")

    assert html =~ "Operations overview"
    assert html =~ operator.email
    refute html =~ " · owner"
  end

  test "a stale non-owner session is denied by HTTP and LiveView owner policies" do
    operator = operator_fixture()
    token = Accounts.generate_user_session_token(operator)
    set_legacy_role!(operator, "viewer")

    conn =
      build_conn()
      |> init_test_session(%{})
      |> put_session(:operator_token, token)
      |> get(~p"/admin")

    assert redirected_to(conn) == ~p"/admin/login"

    assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
             "You must log in to access admin operations."

    socket = %Phoenix.LiveView.Socket{endpoint: Endpoint, router: Router}

    assert {:halt, _socket} =
             AdminAuth.on_mount(:ensure_owner, %{}, %{"operator_token" => token}, socket)
  end

  test "a disabled operator cannot continue using an existing session" do
    operator = operator_fixture()
    conn = log_in_operator(build_conn(), operator)
    assert {:ok, _operator} = Accounts.disable_user(operator)

    conn = get(conn, ~p"/admin")

    assert redirected_to(conn) == ~p"/admin/login"
  end

  test "an authenticated owner receives not found for an unknown tenant" do
    operator = operator_fixture()

    assert_raise Ecto.NoResultsError, fn ->
      build_conn()
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/0")
    end
  end

  test "session, turn, and attempt resources cannot cross tenant scope" do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Scoped Admin Tenant")
    other_tenant = tenant_fixture(name: "Other Admin Tenant")
    scope = Tenants.scope_for_tenant(tenant)

    {:ok, session} = Chat.start_session(scope, origin: "https://scope.example.test")

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Synthetic scoped question",
               client_turn_id: "phase51_scope_turn",
               enqueue?: false
             )

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "fake",
               model: "fake:test",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "phase51 scope"),
               input_message_count: 1,
               metadata: %{"workflow_phase" => "planner"}
             })

    scoped_routes = [
      {~p"/admin/tenants/#{tenant.id}/conversations/#{session.public_id}", "Session workspace"},
      {~p"/admin/tenants/#{tenant.id}/turns/#{turn.public_id}", "Turn workspace"},
      {~p"/admin/tenants/#{tenant.id}/attempts/#{attempt.id}", "LLM attempt inspector"}
    ]

    for {path, heading} <- scoped_routes do
      {:ok, _view, html} =
        build_conn()
        |> log_in_operator(operator)
        |> live(path)

      assert html =~ heading
    end

    cross_tenant_routes = [
      ~p"/admin/tenants/#{other_tenant.id}/conversations/#{session.public_id}",
      ~p"/admin/tenants/#{other_tenant.id}/turns/#{turn.public_id}",
      ~p"/admin/tenants/#{other_tenant.id}/attempts/#{attempt.id}"
    ]

    for path <- cross_tenant_routes do
      assert_raise Ecto.NoResultsError, fn ->
        build_conn()
        |> log_in_operator(operator)
        |> live(path)
      end
    end
  end

  defp set_legacy_role!(operator, role) do
    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE accounts_users DROP CONSTRAINT accounts_users_role_check",
      [],
      log: false
    )

    Ecto.Adapters.SQL.query!(
      Repo,
      "UPDATE accounts_users SET role = $1 WHERE id = $2",
      [role, operator.id],
      log: false
    )
  end
end
