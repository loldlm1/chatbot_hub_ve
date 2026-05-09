defmodule ChatbotHubVeWeb.Admin.SessionControllerTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  alias ChatbotHubVe.Audit

  test "GET /admin redirects unauthenticated operators to login", %{conn: conn} do
    conn = get(conn, ~p"/admin")
    assert redirected_to(conn) == ~p"/admin/login"
  end

  test "operator can log in and log out", %{conn: conn} do
    operator = operator_fixture(email: "admin@example.com", password: "valid-password-123")

    conn =
      post(conn, ~p"/admin/login", %{
        "operator" => %{"email" => "admin@example.com", "password" => "valid-password-123"}
      })

    assert redirected_to(conn) == ~p"/admin"
    assert get_session(conn, :operator_token)

    assert [%{action: "admin.login"}] = Audit.list_events(accounts_user_id: operator.id)

    conn = delete(conn, ~p"/admin/logout")
    assert redirected_to(conn) == ~p"/admin/login"
    assert get_session(conn, :operator_token) == nil
  end

  test "invalid login uses a generic error", %{conn: conn} do
    conn =
      post(conn, ~p"/admin/login", %{
        "operator" => %{"email" => "missing@example.com", "password" => "bad-password"}
      })

    assert html_response(conn, 200) =~ "Invalid email or password"
  end
end
