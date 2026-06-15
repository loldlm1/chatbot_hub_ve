defmodule AgenticAssistantPlatformVeWeb.Admin.EvidenceToolsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo

  test "turn workspace compares at most three safe attempt rows and preserves return state", %{
    conn: conn
  } do
    operator = operator_fixture()
    scope = scope_fixture()
    {session, turn, attempts} = attempt_sequence_fixture(scope, 4)
    [first, second, third, fourth] = attempts

    return_to = ~p"/admin/tenants/#{scope.tenant_id}/conversations?outcome=failed&page_size=10"

    path =
      ~p"/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}?#{%{return_to: return_to, compare: "#{first.id},#{second.id}"}}"

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(path)

    assert html =~ "Compare attempts"
    assert has_element?(view, ~s([data-compared-attempt="#{first.id}"]))
    assert has_element?(view, ~s([data-compared-attempt="#{second.id}"]))
    assert has_element?(view, ~s(a[href="#{return_to}"]), "Back")

    assert has_element?(
             view,
             ~s(a[href="/admin/tenants/#{scope.tenant_id}/exports/turns/#{turn.public_id}"]),
             "Export safe JSON"
           )

    render_click(view, "toggle_compare", %{"attempt_id" => third.id})

    selected = "#{first.id},#{second.id},#{third.id}"

    assert_patch(
      view,
      ~p"/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}?#{%{return_to: return_to, compare: selected}}"
    )

    assert has_element?(view, ~s([data-compared-attempt="#{third.id}"]))

    render_click(view, "toggle_compare", %{"attempt_id" => fourth.id})
    assert render(view) =~ "Compare up to 3 attempts."
    refute has_element?(view, ~s([data-compared-attempt="#{fourth.id}"]))

    attempt_link =
      ~p"/admin/tenants/#{scope.tenant_id}/attempts/#{first.id}?#{%{return_to: ~p"/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}?#{%{return_to: return_to, compare: selected}}"}}"

    assert has_element?(view, ~s(a[href="#{attempt_link}"]), "Attempt #{first.id}")
    assert session.public_id
  end

  test "attempt workspace compares siblings and rejects external or cross-tenant returns", %{
    conn: conn
  } do
    operator = operator_fixture()
    scope = scope_fixture()
    {_session, _turn, [first, second]} = attempt_sequence_fixture(scope, 2)

    safe_return = ~p"/admin/tenants/#{scope.tenant_id}/llm-operations?outcome=failed"

    path =
      ~p"/admin/tenants/#{scope.tenant_id}/attempts/#{first.id}?#{%{return_to: safe_return, compare: "#{first.id},#{second.id}"}}"

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(path)

    assert html =~ "Compare attempts"
    assert has_element?(view, ~s([data-compared-attempt="#{first.id}"]))
    assert has_element?(view, ~s([data-compared-attempt="#{second.id}"]))
    assert has_element?(view, ~s(a[href="#{safe_return}"]), "Back")

    assert has_element?(
             view,
             ~s(a[href="/admin/tenants/#{scope.tenant_id}/exports/attempts/#{first.id}"]),
             "Export safe JSON"
           )

    unsafe_path =
      ~p"/admin/tenants/#{scope.tenant_id}/attempts/#{first.id}?return_to=https%3A%2F%2Fevil.example.test"

    {:ok, unsafe_view, _html} =
      build_conn()
      |> log_in_operator(operator)
      |> live(unsafe_path)

    assert has_element?(
             unsafe_view,
             ~s(a[href^="/admin/tenants/#{scope.tenant_id}/conversations/"]),
             "Back"
           )
  end

  test "session and tenant analytics expose only scoped export actions", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    {session, _turn, _attempts} = attempt_sequence_fixture(scope, 1)

    {:ok, session_view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/conversations/#{session.public_id}")

    assert has_element?(
             session_view,
             ~s(a[href="/admin/tenants/#{scope.tenant_id}/exports/sessions/#{session.public_id}"]),
             "Export safe JSON"
           )

    {:ok, tenant_view, _html} =
      build_conn()
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/llm-operations")

    assert has_element?(
             tenant_view,
             ~s(a[href^="/admin/tenants/#{scope.tenant_id}/exports/analytics?"]),
             "Export aggregate CSV"
           )

    {:ok, global_view, _html} =
      build_conn()
      |> log_in_operator(operator)
      |> live(~p"/admin/analytics")

    refute has_element?(global_view, "a", "Export aggregate CSV")
  end

  defp attempt_sequence_fixture(scope, count) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "EVIDENCE_TOOLS_PRIVATE_MESSAGE",
               client_turn_id: "evidence-tools-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    attempts =
      Enum.map(1..count, fn attempt_number ->
        assert {:ok, started} =
                 Attempts.create_started(scope, %{
                   chat_session_id: session.id,
                   user_message_id: turn.user_message_id,
                   provider: "openrouter",
                   model: "comparison-model-#{attempt_number}",
                   attempt_number: attempt_number,
                   input_hash: :crypto.hash(:sha256, "comparison-#{attempt_number}"),
                   input_message_count: 2,
                   metadata: %{
                     "workflow_phase" => "answer",
                     "route_id" => "comparison:#{attempt_number}",
                     "provider_elapsed_ms" => 100 + attempt_number,
                     "failure_category" => "provider_timeout"
                   }
                 })

        started
        |> Attempt.update_changeset(%{
          status: "failed",
          error_type: "timeout",
          error_message: "EVIDENCE_TOOLS_PRIVATE_PROVIDER_BODY",
          latency_ms: 120 + attempt_number,
          input_tokens: 10 + attempt_number,
          output_tokens: 0,
          estimated_cost_micros: attempt_number
        })
        |> Repo.update!()
      end)

    {session, turn, attempts}
  end
end
