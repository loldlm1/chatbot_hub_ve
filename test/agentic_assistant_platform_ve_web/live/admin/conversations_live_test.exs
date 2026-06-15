defmodule AgenticAssistantPlatformVeWeb.Admin.ConversationsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AdminOperations.Filters
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants

  test "renders an explicit empty state", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Empty Conversations Tenant")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/conversations")

    assert html =~ "Conversations"
    assert html =~ "No conversations yet"
  end

  test "renders aggregate comparison records and excludes raw content and other tenants", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Conversation Tenant")
    scope = Tenants.scope_for_tenant(tenant)
    {session, attempt} = failed_attempt_fixture(scope, "CONVERSATION_LIVE_PRIVATE_MESSAGE")

    other_scope = scope_fixture(name: "Other Conversation Tenant")

    {other_session, _other_attempt} =
      failed_attempt_fixture(other_scope, "OTHER_CONVERSATION_PRIVATE_MESSAGE")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/conversations")

    assert html =~ session.public_id
    assert html =~ "Conversation results"
    assert html =~ "Estimated cost"
    assert has_element?(view, ~s([data-conversation-id="#{session.public_id}"]))

    assert has_element?(
             view,
             ~s([data-diagnosis-category="provider_timeout"][data-diagnosis-recovery="unrecovered"])
           )

    assert html =~ "Advisory only"
    refute html =~ other_session.public_id
    refute html =~ "CONVERSATION_LIVE_PRIVATE_MESSAGE"
    refute html =~ "CONVERSATION_LIVE_PRIVATE_PROVIDER_BODY"
    refute html =~ "OTHER_CONVERSATION_PRIVATE_MESSAGE"
    assert html =~ ~p"/admin/tenants/#{tenant.id}/conversations/#{session.public_id}"
    assert attempt.id
  end

  test "loads and patches canonical URL filters", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Filtered Conversations Tenant")
    scope = Tenants.scope_for_tenant(tenant)
    {session, _attempt} = succeeded_attempt_fixture(scope)
    set_session_status(session, "closed")

    filters =
      Filters.parse!(%{
        "id" => session.public_id,
        "status" => "closed",
        "outcome" => "succeeded",
        "min_tokens" => "20",
        "max_tokens" => "40",
        "min_cost_micros" => "5",
        "max_cost_micros" => "20",
        "sort" => "tokens_desc",
        "page_size" => "10"
      })

    path = ~p"/admin/tenants/#{tenant.id}/conversations?#{Filters.to_query_params(filters)}"

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(path)

    assert has_element?(view, ~s([data-conversation-id="#{session.public_id}"]))

    render_submit(view, "filter", %{
      "filters" => %{
        "id" => session.public_id,
        "status" => "closed",
        "outcome" => "succeeded",
        "from" => "",
        "to" => "",
        "model" => "",
        "route" => "",
        "phase" => "",
        "min_tokens" => "20",
        "max_tokens" => "40",
        "min_cost_micros" => "5",
        "max_cost_micros" => "20",
        "sort" => "tokens_desc",
        "page_size" => "10"
      }
    })

    assert_patch(view, path)
  end

  test "distinguishes invalid and filtered-empty states", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Normalized Conversations Tenant")
    scope = Tenants.scope_for_tenant(tenant)
    {_session, _attempt} = succeeded_attempt_fixture(scope)

    {:ok, _view, invalid_html} =
      conn
      |> log_in_operator(operator)
      |> live(
        ~p"/admin/tenants/#{tenant.id}/conversations?id=unsafe&status=destroyed&min_tokens=-1"
      )

    assert invalid_html =~ "Some filters were normalized"
    assert invalid_html =~ "session public id must be a valid chat session public ID"
    assert invalid_html =~ "session status is not an allowed value"
    assert invalid_html =~ "min tokens must be between"

    filters = Filters.parse!(%{"outcome" => "failed"})

    filtered_path =
      ~p"/admin/tenants/#{tenant.id}/conversations?#{Filters.to_query_params(filters)}"

    {:ok, _view, filtered_html} =
      conn
      |> log_in_operator(operator)
      |> live(filtered_path)

    assert filtered_html =~ "No conversations match these filters"
    refute filtered_html =~ "No conversations yet"
  end

  test "detail back link preserves the filtered list state and rejects cross-tenant returns", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Return Path Tenant")
    scope = Tenants.scope_for_tenant(tenant)
    {session, _attempt} = failed_attempt_fixture(scope, "RETURN_PATH_PRIVATE_MESSAGE")
    [turn] = Chat.list_recent_turns(scope, session, limit: 1)

    filters = Filters.parse!(%{"outcome" => "failed", "sort" => "oldest", "page_size" => "10"})
    return_to = ~p"/admin/tenants/#{tenant.id}/conversations?#{Filters.to_query_params(filters)}"

    detail_path =
      ~p"/admin/tenants/#{tenant.id}/conversations/#{session.public_id}?#{%{return_to: return_to}}"

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(detail_path)

    assert has_element?(view, ~s(a[href="#{return_to}"]), "Back")

    current_detail =
      ~p"/admin/tenants/#{tenant.id}/conversations/#{session.public_id}?#{%{return_to: return_to}}"

    turn_detail =
      ~p"/admin/tenants/#{tenant.id}/turns/#{turn.public_id}?#{%{return_to: current_detail}}"

    assert has_element?(view, ~s(a[href="#{turn_detail}"]), "Open turn")

    {:ok, turn_view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(turn_detail)

    assert has_element?(turn_view, ~s(a[href="#{current_detail}"]), "Back")

    other_tenant = tenant_fixture()

    unsafe_return =
      ~p"/admin/tenants/#{other_tenant.id}/conversations?#{Filters.to_query_params(filters)}"

    unsafe_detail =
      ~p"/admin/tenants/#{tenant.id}/conversations/#{session.public_id}?#{%{return_to: unsafe_return}}"

    {:ok, unsafe_view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(unsafe_detail)

    assert has_element?(
             unsafe_view,
             ~s(a[href="/admin/tenants/#{tenant.id}/conversations"]),
             "Back"
           )
  end

  test "session and turn pages separate runtime failures from provider attempt failures", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Runtime Diagnosis Tenant")
    scope = Tenants.scope_for_tenant(tenant)
    {session, turn, _attempt} = runtime_worker_failed_turn_fixture(scope)

    {:ok, _view, session_html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/conversations/#{session.public_id}")

    assert session_html =~ "Provider attempt failures"
    assert session_html =~ "Runtime worker failures"
    assert session_html =~ "Failed turns"
    assert session_html =~ ~s(data-diagnosis-category="runtime_worker_crash")
    assert session_html =~ "Fix the runtime exception path"
    refute session_html =~ "ana@example.com"

    {:ok, _view, turn_html} =
      build_conn()
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/turns/#{turn.public_id}")

    assert turn_html =~ "Provider attempt failures"
    assert turn_html =~ "Runtime worker failures"
    assert turn_html =~ "Failed turn"
    assert turn_html =~ ~s(data-diagnosis-category="runtime_worker_crash")
    assert turn_html =~ "Fix the runtime exception path"
    refute turn_html =~ "ana@example.com"
  end

  defp failed_attempt_fixture(scope, private_message) do
    {session, turn} = session_turn_fixture(scope, private_message)

    attempt =
      attempt_fixture(scope, session, turn, %{
        status: "failed",
        error_type: "timeout",
        error_message: "CONVERSATION_LIVE_PRIVATE_PROVIDER_BODY",
        latency_ms: 120,
        input_tokens: 24,
        output_tokens: 0,
        estimated_cost_micros: 12
      })

    {session, attempt}
  end

  defp runtime_worker_failed_turn_fixture(scope) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "ana@example.com",
               client_turn_id: "conversations-runtime-#{System.unique_integer([:positive])}"
             )

    attempt =
      attempt_fixture(scope, session, turn, %{
        status: "succeeded",
        latency_ms: 100,
        input_tokens: 14,
        output_tokens: 5,
        estimated_cost_micros: 6
      })

    now = DateTime.utc_now(:second)

    turn =
      turn
      |> Turn.update_changeset(%{
        status: "failed",
        public_status: "failed",
        completed_at: now,
        error_type: "provider_unavailable",
        error_message: "ana@example.com",
        metadata: %{"failure_category" => "runtime_worker_crash"}
      })
      |> Repo.update!()

    from(job in Oban.Job,
      where:
        fragment("?->>?", job.args, ^"chat_turn_id") == ^Integer.to_string(turn.id) and
          job.worker == ^"AgenticAssistantPlatformVe.Chat.Workers.TurnWorker"
    )
    |> Repo.update_all(
      set: [
        state: "discarded",
        attempt: 1,
        attempted_at: now,
        errors: [
          %{
            "at" => DateTime.to_iso8601(now),
            "attempt" => 1,
            "error" => "** (CaseClauseError) no case clause matching"
          }
        ]
      ]
    )

    {session, turn, attempt}
  end

  defp succeeded_attempt_fixture(scope) do
    {session, turn} = session_turn_fixture(scope, "SUCCEEDED_PRIVATE_MESSAGE")

    attempt =
      attempt_fixture(scope, session, turn, %{
        status: "succeeded",
        latency_ms: 80,
        input_tokens: 20,
        output_tokens: 10,
        estimated_cost_micros: 10
      })

    {session, attempt}
  end

  defp session_turn_fixture(scope, private_message) do
    session = chat_session_fixture(scope, metadata: %{"private" => private_message})

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, private_message,
               client_turn_id: "conversations-live-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    {session, turn}
  end

  defp attempt_fixture(scope, session, turn, attrs) do
    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: turn.user_message_id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: System.unique_integer([:positive]),
        input_hash: :crypto.hash(:sha256, "conversations-live-#{inspect(attrs)}"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "answer", "route_id" => "openrouter:preferred"}
      })

    attempt
    |> Attempt.update_changeset(attrs)
    |> Repo.update!()
  end

  defp set_session_status(%Session{} = session, status) do
    session
    |> Session.update_changeset(%{status: status})
    |> Repo.update!()
  end
end
