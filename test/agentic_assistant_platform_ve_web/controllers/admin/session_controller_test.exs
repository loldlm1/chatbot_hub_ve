defmodule AgenticAssistantPlatformVeWeb.Admin.SessionControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Repo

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

  test "legacy non-owner login uses the same generic error", %{conn: conn} do
    operator = operator_fixture(password: "valid-password-123")
    set_legacy_role!(operator, "admin")

    conn =
      post(conn, ~p"/admin/login", %{
        "operator" => %{
          "email" => operator.email,
          "password" => "valid-password-123"
        }
      })

    assert html_response(conn, 200) =~ "Invalid email or password"
    refute get_session(conn, :operator_token)
    assert Audit.list_events(accounts_user_id: operator.id, action: "admin.login") == []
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
