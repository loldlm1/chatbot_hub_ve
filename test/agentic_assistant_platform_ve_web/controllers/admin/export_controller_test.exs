defmodule AgenticAssistantPlatformVeWeb.Admin.ExportControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo

  test "owner downloads safe JSON with non-cacheable headers and content-free audit", %{
    conn: conn
  } do
    operator = operator_fixture()
    scope = scope_fixture()
    {session, _turn, attempt} = failed_attempt_fixture(scope)

    path = ~p"/admin/tenants/#{scope.tenant_id}/exports/attempts/#{attempt.id}"

    log =
      capture_log(fn ->
        conn =
          conn
          |> log_in_operator(operator)
          |> get(path)

        assert response(conn, 200) =~ "agentic_assistant_platform_ve_admin_export"
        assert get_resp_header(conn, "content-type") == ["application/json; charset=utf-8"]
        assert get_resp_header(conn, "cache-control") == ["no-store, private, max-age=0"]
        assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
        assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]

        [disposition] = get_resp_header(conn, "content-disposition")
        assert disposition =~ "attachment;"
        assert disposition =~ scope.tenant_public_id
        assert disposition =~ ".json"

        refute conn.resp_body =~ "CONTROLLER_PRIVATE_CUSTOMER_MESSAGE"
        refute conn.resp_body =~ "CONTROLLER_PRIVATE_PROVIDER_BODY"
        refute conn.resp_body =~ "aapv_adm_controller_private"
      end)

    refute log =~ "CONTROLLER_PRIVATE_CUSTOMER_MESSAGE"
    refute log =~ "CONTROLLER_PRIVATE_PROVIDER_BODY"
    refute log =~ "aapv_adm_controller_private"

    assert [event] = Audit.list_events(action: "admin.export", tenant_id: scope.tenant_id)
    assert event.accounts_user_id == operator.id
    assert event.target_id == to_string(attempt.id)

    assert Map.keys(event.metadata) |> Enum.sort() ==
             ~w(filters_hash kind result row_count scope)

    assert event.metadata["kind"] == "attempt"
    assert event.metadata["result"] == "succeeded"
    assert event.metadata["scope"] == "tenant"
    assert String.length(event.metadata["filters_hash"]) == 64
    assert is_integer(event.metadata["row_count"])
    refute inspect(event) =~ "CONTROLLER_PRIVATE_CUSTOMER_MESSAGE"
    refute inspect(event) =~ "CONTROLLER_PRIVATE_PROVIDER_BODY"
    assert session.public_id
  end

  test "unauthenticated and cross-tenant exports fail without content", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    other_scope = scope_fixture()
    {_session, _turn, attempt} = failed_attempt_fixture(scope)

    path = ~p"/admin/tenants/#{scope.tenant_id}/exports/attempts/#{attempt.id}"
    assert redirected_to(get(conn, path)) == ~p"/admin/login"

    cross_path =
      ~p"/admin/tenants/#{other_scope.tenant_id}/exports/attempts/#{attempt.id}"

    cross_conn =
      build_conn()
      |> log_in_operator(operator)
      |> get(cross_path)

    assert response(cross_conn, 404) == "Export unavailable."
    refute cross_conn.resp_body =~ "CONTROLLER_PRIVATE_CUSTOMER_MESSAGE"

    assert [event] =
             Audit.list_events(action: "admin.export", tenant_id: other_scope.tenant_id)

    assert event.metadata["result"] == "rejected"
    assert event.metadata["row_count"] == 0
  end

  test "tenant analytics CSV preserves filter scope and safe download headers", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    {_session, _turn, _attempt} = failed_attempt_fixture(scope)
    today = Date.utc_today() |> Date.to_iso8601()

    conn =
      conn
      |> log_in_operator(operator)
      |> get(
        ~p"/admin/tenants/#{scope.tenant_id}/exports/analytics?from=#{today}&to=#{today}&tenant=999999"
      )

    assert response(conn, 200) =~ ~s("date","attempts","succeeded","failed")
    assert get_resp_header(conn, "content-type") == ["text/csv; charset=utf-8"]
    [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ ".csv"
    refute conn.resp_body =~ "CONTROLLER_PRIVATE_CUSTOMER_MESSAGE"
  end

  defp failed_attempt_fixture(scope) do
    session =
      chat_session_fixture(scope,
        metadata: %{
          "private" => "CONTROLLER_PRIVATE_CUSTOMER_MESSAGE",
          "token" => "aapv_adm_controller_private"
        }
      )

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "CONTROLLER_PRIVATE_CUSTOMER_MESSAGE",
               client_turn_id: "controller-export-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    assert {:ok, started} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "controller-export-model",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "controller export"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => "answer",
                 "route_id" => "openrouter:preferred",
                 "failure_category" => "provider_timeout"
               }
             })

    attempt =
      started
      |> Attempt.update_changeset(%{
        status: "failed",
        error_type: "timeout",
        error_message: "CONTROLLER_PRIVATE_PROVIDER_BODY",
        latency_ms: 150,
        input_tokens: 20,
        output_tokens: 0,
        estimated_cost_micros: 5
      })
      |> Repo.update!()

    {session, turn, attempt}
  end
end
