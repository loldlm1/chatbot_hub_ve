defmodule ChatbotHubVeWeb.Admin.DashboardLiveTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  test "renders for authenticated operators", %{conn: conn} do
    operator = operator_fixture()

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin")

    assert html =~ "Operations dashboard"
  end

  test "redirects unauthenticated live access", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/admin/login"}}} = live(conn, ~p"/admin")
  end
end
