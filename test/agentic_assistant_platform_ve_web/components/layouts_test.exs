defmodule AgenticAssistantPlatformVeWeb.LayoutsTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVeWeb.Layouts

  defmodule Harness do
    use AgenticAssistantPlatformVeWeb, :html

    attr :operator, :map, required: true
    attr :current_path, :string, required: true

    def admin_shell(assigns) do
      ~H"""
      <Layouts.app
        flash={%{}}
        current_operator={@operator}
        current_path={@current_path}
        section={:admin}
      >
        <h1>Shell content</h1>
      </Layouts.app>
      """
    end
  end

  test "desktop and mobile navigation expose the same destinations and current section" do
    operator = %{
      email: "owner@example.test",
      hashed_password: "PRIVATE_PASSWORD_HASH",
      session_token: "PRIVATE_SESSION_TOKEN"
    }

    html =
      render_component(&Harness.admin_shell/1,
        operator: operator,
        current_path: "/admin/system/jobs"
      )

    for destination <- [
          ~s(href="/admin"),
          ~s(href="/admin/tenants"),
          ~s(href="/admin/analytics"),
          ~s(href="/admin/economics"),
          ~s(href="/admin/runtime/models"),
          ~s(href="/admin/system/jobs")
        ] do
      assert count_occurrences(html, destination) >= 2
    end

    assert html =~ ~s(data-admin-nav="desktop")
    assert html =~ ~s(data-admin-nav="mobile")
    assert html =~ ~s(aria-current="page")
    assert html =~ "Jobs"
    assert html =~ ~s(aria-label="Breadcrumb")
    assert html =~ "owner@example.test"
    refute html =~ "PRIVATE_PASSWORD_HASH"
    refute html =~ "PRIVATE_SESSION_TOKEN"
  end

  test "tenant routes keep Tenants current and expose a bounded breadcrumb label" do
    html =
      render_component(&Harness.admin_shell/1,
        operator: %{email: "owner@example.test"},
        current_path: "/admin/tenants/42/attempts/123"
      )

    assert html =~ "Attempt audit"
    assert html =~ ~r/href="\/admin\/tenants"[^>]*aria-current="page"/
    assert html =~ "admin-breadcrumbs"
  end

  test "root layout has no inline scripts and browser CSP requires self-hosted scripts", %{
    conn: conn
  } do
    conn = get(conn, ~p"/admin/login")
    html = html_response(conn, 200)
    csp = get_resp_header(conn, "content-security-policy") |> List.first()

    assert html =~ ~s(src="/assets/js/app.js")
    assert Regex.scan(~r/<script(?![^>]*\bsrc=)[^>]*>/, html) == []
    assert csp =~ "script-src 'self'"
    refute csp =~ "script-src 'self' 'unsafe-inline'"
  end

  defp count_occurrences(value, pattern) do
    value
    |> String.split(pattern)
    |> length()
    |> Kernel.-(1)
  end
end
