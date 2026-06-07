defmodule ChatbotHubVeWeb.AdminAuthTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  alias ChatbotHubVe.Accounts
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.Tenants

  @protected_paths [
    "/admin",
    "/admin/economics",
    "/admin/tenants",
    "/admin/tenants/1",
    "/admin/tenants/1/api-keys",
    "/admin/tenants/1/connections",
    "/admin/tenants/1/catalog",
    "/admin/tenants/1/catalog/1",
    "/admin/tenants/1/sync-runs",
    "/admin/tenants/1/rag",
    "/admin/tenants/1/activity",
    "/admin/tenants/1/chat-sessions/chv_session",
    "/admin/tenants/1/chat-turns/chv_turn",
    "/admin/tenants/1/llm-attempts/1",
    "/admin/jobs",
    "/admin/openrouter-models"
  ]

  test "every protected admin GET redirects an unauthenticated operator to login" do
    for path <- @protected_paths do
      conn = get(build_conn(), path)

      assert redirected_to(conn) == ~p"/admin/login",
             "expected #{path} to redirect to the admin login"
    end
  end

  test "active owner, admin, and viewer roles can currently mount the dashboard" do
    for role <- ~w(owner admin viewer) do
      operator = operator_fixture(role: role)

      {:ok, _view, html} =
        build_conn()
        |> log_in_operator(operator)
        |> live(~p"/admin")

      assert html =~ "Operations dashboard"
      assert html =~ role
    end
  end

  test "a disabled operator cannot continue using an existing session" do
    operator = operator_fixture(role: "owner")
    conn = log_in_operator(build_conn(), operator)
    assert {:ok, _operator} = Accounts.disable_user(operator)

    conn = get(conn, ~p"/admin")

    assert redirected_to(conn) == ~p"/admin/login"
  end

  test "an authenticated owner receives not found for an unknown tenant" do
    operator = operator_fixture(role: "owner")

    assert_raise Ecto.NoResultsError, fn ->
      build_conn()
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/0")
    end
  end

  test "session, turn, and attempt resources cannot cross tenant scope" do
    operator = operator_fixture(role: "owner")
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
      {~p"/admin/tenants/#{tenant.id}/chat-sessions/#{session.public_id}", "Chat session audit"},
      {~p"/admin/tenants/#{tenant.id}/chat-turns/#{turn.public_id}", "Chat turn audit"},
      {~p"/admin/tenants/#{tenant.id}/llm-attempts/#{attempt.id}", "LLM attempt audit"}
    ]

    for {path, heading} <- scoped_routes do
      {:ok, _view, html} =
        build_conn()
        |> log_in_operator(operator)
        |> live(path)

      assert html =~ heading
    end

    cross_tenant_routes = [
      ~p"/admin/tenants/#{other_tenant.id}/chat-sessions/#{session.public_id}",
      ~p"/admin/tenants/#{other_tenant.id}/chat-turns/#{turn.public_id}",
      ~p"/admin/tenants/#{other_tenant.id}/llm-attempts/#{attempt.id}"
    ]

    for path <- cross_tenant_routes do
      assert_raise Ecto.NoResultsError, fn ->
        build_conn()
        |> log_in_operator(operator)
        |> live(path)
      end
    end
  end
end
