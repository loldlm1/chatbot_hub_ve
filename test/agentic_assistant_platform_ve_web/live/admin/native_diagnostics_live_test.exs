defmodule AgenticAssistantPlatformVeWeb.Admin.NativeDiagnosticsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Chat, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{TurnExecution, MemoryFixtures}

  test "owner sees native runs and retained redacted messages through scoped conversation navigation",
       %{conn: conn} do
    MemoryFixtures.enable()
    operator = operator_fixture()
    scope = scope_fixture()
    session = chat_session_fixture(scope, metadata: %{secret: "PRIVATE-ASSIGN"})

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "ana@example.com",
        client_turn_id: "native-contract-regression",
        enqueue?: false
      )

    {:ok, run} = TurnExecution.enqueue(scope, turn)

    for path <- [
          ~p"/admin/tenants/#{scope.tenant_id}/conversations/#{session.public_id}",
          ~p"/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}"
        ] do
      {:ok, view, _} = conn |> log_in_operator(operator) |> live(path)
      assert has_element?(view, "[data-native-diagnostics]")
      refute render(view) =~ "[EMAIL]"
      assert has_element?(view, "a[href*='/admin/agent-runs/']", run.id)
      assert has_element?(view, "td", run.id)
      refute has_element?(view, "a[download]")
      refute render(view) =~ "PRIVATE-ASSIGN"
      refute render(view) =~ "ana@example.com"
    end

    foreign = scope_fixture()

    assert_raise Ecto.NoResultsError, fn ->
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{foreign.tenant_id}/turns/#{turn.public_id}")
    end

    Repo.update_all(from(m in Chat.Message, where: m.chat_session_id == ^session.id),
      set: [retention_until: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    {:ok, view, _} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/conversations/#{session.public_id}")

    refute has_element?(view, "details li", "[EMAIL]")
  end

  test "native global and tenant analytics have no builder or export controls", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()

    for path <- [
          ~p"/admin",
          ~p"/admin/analytics",
          ~p"/admin/tenants/#{scope.tenant_id}/llm-operations",
          ~p"/admin/tenants/#{scope.tenant_id}/conversations"
        ] do
      {:ok, view, _} = conn |> log_in_operator(operator) |> live(path)
      refute has_element?(view, "a[download]")
      refute has_element?(view, "a[href*='/workflows']")
      refute has_element?(view, "a[href*='/exports/']")
    end
  end
end
