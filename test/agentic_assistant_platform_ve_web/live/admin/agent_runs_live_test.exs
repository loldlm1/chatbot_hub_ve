defmodule AgenticAssistantPlatformVeWeb.Admin.AgentRunsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  alias AgenticAssistantPlatformVe.AgentRuntime
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, MemoryFixtures, Traces}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections
  alias AgenticAssistantPlatformVe.Accounts

  test "owner lists selected scope and expands filtered content only after an explicit event", %{
    conn: conn
  } do
    MemoryFixtures.enable()
    tenant = scope_fixture()
    scope = {:tenant, tenant.tenant_id}
    session = chat_session_fixture(tenant)

    {:ok, run} =
      AgentRuntime.enqueue(scope, %{profile: "storefront", chat_session_id: session.id})

    {:ok, lease} = Admission.claim(scope, run.id)

    {:ok, event} =
      Traces.record(lease, "model", %{phase: "finished"}, %{
        "answer" => "VISIBLE-ON-EXPANSION ana@example.com"
      })

    operator = operator_fixture()
    conn = log_in_operator(conn, operator)
    selector = "tenant:#{tenant.tenant_id}"
    {:ok, index, _} = live(conn, "/admin/agent-runs?scope=#{selector}")
    assert has_element?(index, "a", run.id)
    {:ok, view, initial} = live(conn, "/admin/agent-runs/#{run.id}?scope=#{selector}")
    refute initial =~ "VISIBLE-ON-EXPANSION"
    assert has_element?(view, "button[phx-value-event='#{event.id}']")
    html = view |> element("button[phx-value-event='#{event.id}']") |> render_click()
    assert html =~ "VISIBLE-ON-EXPANSION"
    assert html =~ "[EMAIL]"
    refute html =~ "ana@example.com"
    refute has_element?(view, "button", "Aprobar")
    refute has_element?(view, "a[download]")
    {:ok, owner} = Connections.owner_session(get_session(conn, :operator_token))
    assert owner.owner_id == operator.id
    Accounts.delete_user_session_token(get_session(conn, :operator_token))

    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(conn, "/admin/agent-runs/#{run.id}?scope=#{selector}")
  end

  test "foreign run IDs never render in a selected tenant", %{conn: conn} do
    MemoryFixtures.enable()
    tenant = scope_fixture()
    session = chat_session_fixture(tenant)

    {:ok, run} =
      AgentRuntime.enqueue({:tenant, tenant.tenant_id}, %{
        profile: "storefront",
        chat_session_id: session.id
      })

    other = scope_fixture()
    operator = operator_fixture()

    assert {:error, {:live_redirect, %{to: "/admin/agent-runs"}}} =
             conn
             |> log_in_operator(operator)
             |> live("/admin/agent-runs/#{run.id}?scope=tenant:#{other.tenant_id}")
  end
end
