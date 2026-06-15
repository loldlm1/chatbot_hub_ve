defmodule AgenticAssistantPlatformVe.AdminOperations.ReadModelsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.ConversationExplorer
  alias AgenticAssistantPlatformVe.AdminOperations.Filters
  alias AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAudit
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview
  alias AgenticAssistantPlatformVe.AdminOperations.TenantWorkspace
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Widget

  test "overview returns a named aggregate-only contract" do
    scope = scope_fixture()
    session = chat_session_fixture(scope, metadata: %{"private" => "OVERVIEW_PRIVATE"})

    assert {:ok, _message} =
             Chat.append_user_message(scope, session, "OVERVIEW_PRIVATE_MESSAGE")

    assert %OperationsOverview{} = overview = AdminOperations.dashboard_summary()
    assert overview.tenants["active"] == 1
    assert overview.chat_sessions["active"] == 1
    assert overview.coverage.raw_content == :excluded
    refute inspect(overview) =~ "OVERVIEW_PRIVATE"
  end

  test "tenant workspace requires a scope and excludes other tenant records" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    other_session = chat_session_fixture(other_scope)

    assert {:ok, _message} =
             Chat.append_user_message(scope, session, "WORKSPACE_PRIVATE_MESSAGE")

    assert {:ok, _message} =
             Chat.append_user_message(other_scope, other_session, "OTHER_PRIVATE_MESSAGE")

    assert %TenantWorkspace{} = workspace = AdminOperations.tenant_workspace(scope)
    assert workspace.tenant_id == scope.tenant_id
    assert workspace.chat_activity.messages == 1
    assert workspace.coverage.raw_content == :excluded
    assert Enum.any?(workspace.areas, &(&1.key == :configuration))
    assert Enum.any?(workspace.areas, &(&1.state == :unknown))
    assert workspace.overall_health == :unknown
    refute inspect(workspace) =~ "WORKSPACE_PRIVATE_MESSAGE"
    refute inspect(workspace) =~ "OTHER_PRIVATE_MESSAGE"

    assert_raise FunctionClauseError, fn ->
      AdminOperations.tenant_workspace(scope.tenant_id)
    end
  end

  test "tenant workspace reports configured health and bounded recent issues" do
    scope = scope_fixture()
    origin_fixture(scope)
    _widget_key = widget_key_fixture(scope)
    {:ok, _settings} = Widget.get_or_create_settings(scope)
    session = chat_session_fixture(scope, metadata: %{"private" => "TENANT_OVERVIEW_PRIVATE"})

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "TENANT_OVERVIEW_PRIVATE_MESSAGE",
               client_turn_id: "tenant_overview_issue",
               enqueue?: false
             )

    failed =
      attempt_fixture(scope, session, turn,
        status: "failed",
        model: "openai/gpt-oss-120b",
        error_type: "timeout",
        error_message: "TENANT_OVERVIEW_PRIVATE_PROVIDER_BODY",
        input_tokens: 12,
        output_tokens: 0,
        estimated_cost_micros: 4
      )

    workspace = AdminOperations.tenant_workspace(scope)

    assert workspace.data_state == :degraded
    assert workspace.overall_health == :attention
    assert Enum.find(workspace.areas, &(&1.key == :configuration)).state == :healthy
    assert Enum.find(workspace.areas, &(&1.key == :widget)).state == :healthy
    assert Enum.find(workspace.areas, &(&1.key == :llm)).state == :attention

    assert [
             %{
               type: :llm_attempt,
               id: attempt_id,
               session_public_id: session_public_id,
               detail: "timeout"
             }
             | _
           ] = workspace.recent_issues

    assert attempt_id == failed.id
    assert session_public_id == session.public_id
    refute inspect(workspace) =~ "TENANT_OVERVIEW_PRIVATE"
    refute inspect(workspace) =~ "TENANT_OVERVIEW_PRIVATE_MESSAGE"
    refute inspect(workspace) =~ "TENANT_OVERVIEW_PRIVATE_PROVIDER_BODY"
  end

  test "conversation explorer is tenant scoped, ordered, limited, and one query" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    now = DateTime.utc_now(:second)

    oldest = chat_session_fixture(scope)
    middle = chat_session_fixture(scope)
    newest = chat_session_fixture(scope)
    other = chat_session_fixture(other_scope)

    set_last_seen(oldest, DateTime.add(now, -30, :minute))
    set_last_seen(middle, DateTime.add(now, -20, :minute))
    set_last_seen(newest, DateTime.add(now, -10, :minute))
    set_last_seen(other, DateTime.add(now, 10, :minute))

    filters = Filters.parse!(%{"page_size" => "2"})
    handler_id = "conversation-explorer-query-count-#{System.unique_integer([:positive])}"
    parent = self()

    :ok =
      :telemetry.attach(
        handler_id,
        [:agentic_assistant_platform_ve, :repo, :query],
        fn _event, _measurements, _metadata, _config -> send(parent, :repo_query) end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    assert %ConversationExplorer{} =
             explorer =
             AdminOperations.conversation_explorer(scope, filters)

    assert Enum.map(explorer.rows, & &1.session_public_id) == [
             newest.public_id,
             middle.public_id
           ]

    refute Enum.any?(explorer.rows, &(&1.session_public_id == other.public_id))
    assert explorer.page.has_more
    assert is_binary(explorer.page.next_cursor)
    assert explorer.data_state == :ready
    assert_receive :repo_query
    refute_receive :repo_query
    :ok = :telemetry.detach(handler_id)

    next_filters =
      Filters.parse!(%{"page_size" => "2", "cursor" => explorer.page.next_cursor})

    assert %ConversationExplorer{rows: [next_row], page: %{has_more: false}} =
             AdminOperations.conversation_explorer(scope, next_filters)

    assert next_row.session_public_id == oldest.public_id
  end

  test "conversation explorer exposes safe aggregate recovery data and filters" do
    scope = scope_fixture()
    session = chat_session_fixture(scope, metadata: %{"private" => "SESSION_PRIVATE"})

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "CUSTOMER_PRIVATE_MESSAGE",
               client_turn_id: "conversation_explorer_recovery",
               enqueue?: false
             )

    failed =
      attempt_fixture(scope, session, turn,
        status: "failed",
        model: "openai/gpt-oss-120b",
        latency_ms: 120,
        input_tokens: 20,
        output_tokens: 3,
        estimated_cost_micros: 11,
        metadata: %{
          "workflow_phase" => "tool_orchestrator",
          "route_id" => "openrouter:preferred",
          "failure_category" => "provider_timeout"
        }
      )

    _succeeded =
      attempt_fixture(scope, session, turn,
        status: "succeeded",
        model: "openai/gpt-oss-120b",
        latency_ms: 80,
        input_tokens: 21,
        output_tokens: 7,
        estimated_cost_micros: 13,
        metadata: %{
          "workflow_phase" => "tool_orchestrator",
          "route_id" => "openrouter:preferred"
        }
      )

    assert failed.status == "failed"

    filters =
      Filters.parse!(%{
        "outcome" => "recovered",
        "phase" => "tool_orchestrator",
        "route" => "openrouter:preferred",
        "model" => "openai/gpt-oss-120b",
        "diagnosis" => "provider_timeout"
      })

    assert %ConversationExplorer{rows: [row]} =
             AdminOperations.conversation_explorer(scope, filters)

    assert row.session_public_id == session.public_id
    assert row.outcome == :recovered
    assert row.recovered
    assert row.turn_count == 1
    assert row.attempt_count == 2
    assert row.failure_count == 1
    assert row.diagnosis.category == "provider_timeout"
    assert row.diagnosis.recovery_state == :recovered
    assert row.diagnosis.severity == :warning
    assert row.average_latency_ms == 100
    assert row.input_tokens == 41
    assert row.output_tokens == 10
    assert row.estimated_cost_micros == 24

    safe_dump = inspect(row)
    refute safe_dump =~ "CUSTOMER_PRIVATE_MESSAGE"
    refute safe_dump =~ "SESSION_PRIVATE"
    refute Map.has_key?(Map.from_struct(row), :metadata)
    refute Map.has_key?(Map.from_struct(row), :error_message)
    refute Map.has_key?(Map.from_struct(row), :session_id)
  end

  test "diagnosis category and sibling recovery agree across operations read models" do
    scope = scope_fixture()
    session = chat_session_fixture(scope, metadata: %{"private" => "DIAGNOSIS_SESSION_PRIVATE"})

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "DIAGNOSIS_CUSTOMER_PRIVATE",
               client_turn_id: "diagnosis_cross_surface",
               enqueue?: false
             )

    failed =
      attempt_fixture(scope, session, turn,
        status: "failed",
        model: "openai/gpt-oss-120b",
        error_type: "timeout",
        error_message: "DIAGNOSIS_PROVIDER_PRIVATE",
        metadata: %{
          "workflow_phase" => "planner",
          "provider_correlation" => %{"provider_request_id" => "PRIVATE_PROVIDER_ID"}
        }
      )

    _succeeded =
      attempt_fixture(scope, session, turn,
        status: "succeeded",
        model: "openai/gpt-oss-120b",
        metadata: %{"workflow_phase" => "planner"}
      )

    overview = AdminOperations.dashboard_summary()
    event = Enum.find(overview.recent_events, &(&1.attempt_id == failed.id))
    workspace = AdminOperations.tenant_workspace(scope)
    issue = Enum.find(workspace.recent_issues, &(&1.id == failed.id))

    explorer =
      AdminOperations.conversation_explorer(
        scope,
        Filters.parse!(%{"id" => session.public_id})
      )

    assert [row] = explorer.rows
    assert {:ok, session_audit} = AdminOperations.chat_session_audit(scope, session.public_id)
    assert {:ok, turn_audit} = AdminOperations.turn_audit(scope, turn.public_id)
    assert {:ok, attempt_audit} = LLMAttemptAudit.get(scope, failed.id)

    diagnoses = [
      event.diagnosis,
      issue.diagnosis,
      row.diagnosis,
      session_audit.primary_diagnosis,
      turn_audit.primary_diagnosis,
      attempt_audit.diagnosis
    ]

    assert Enum.all?(diagnoses, &(&1.category == "provider_timeout"))
    assert Enum.all?(diagnoses, &(&1.recovery_state == :recovered))
    assert Enum.all?(diagnoses, &(&1.severity == :warning))
    assert diagnoses |> Enum.map(& &1.evidence) |> Enum.uniq() |> length() == 1
    assert "attempt.error_type" in hd(diagnoses).evidence
    assert "attempt.siblings.status" in hd(diagnoses).evidence
    assert attempt_audit.summary.healing.recovered? == true
    assert attempt_audit.summary.healing.succeeded_after? == true
    assert attempt_audit.raw_safe_metadata.raw_provider_body_available? == false

    safe_dump = inspect(diagnoses)
    refute safe_dump =~ "DIAGNOSIS_SESSION_PRIVATE"
    refute safe_dump =~ "DIAGNOSIS_CUSTOMER_PRIVATE"
    refute safe_dump =~ "DIAGNOSIS_PROVIDER_PRIVATE"
    refute safe_dump =~ "PRIVATE_PROVIDER_ID"
    refute inspect(attempt_audit) =~ "PRIVATE_PROVIDER_ID"
  end

  test "conversation explorer filters exact safe IDs, statuses, tokens, and costs" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    matching = chat_session_fixture(scope)
    excluded = chat_session_fixture(scope)
    other = chat_session_fixture(other_scope)

    {matching_turn, excluded_turn, other_turn} =
      {
        turn_fixture(scope, matching, "matching"),
        turn_fixture(scope, excluded, "excluded"),
        turn_fixture(other_scope, other, "other")
      }

    _matching_attempt =
      attempt_fixture(scope, matching, matching_turn,
        status: "succeeded",
        model: "openai/gpt-oss-120b",
        input_tokens: 70,
        output_tokens: 30,
        estimated_cost_micros: 50
      )

    _excluded_attempt =
      attempt_fixture(scope, excluded, excluded_turn,
        status: "succeeded",
        model: "openai/gpt-oss-120b",
        input_tokens: 10,
        output_tokens: 5,
        estimated_cost_micros: 5
      )

    _other_attempt =
      attempt_fixture(other_scope, other, other_turn,
        status: "succeeded",
        model: "openai/gpt-oss-120b",
        input_tokens: 80,
        output_tokens: 40,
        estimated_cost_micros: 70
      )

    set_session_status(matching, "closed")
    set_session_status(excluded, "closed")
    set_session_status(other, "closed")

    filters =
      Filters.parse!(%{
        "id" => matching.public_id,
        "status" => "closed",
        "min_tokens" => "90",
        "max_tokens" => "110",
        "min_cost_micros" => "40",
        "max_cost_micros" => "60"
      })

    assert %ConversationExplorer{rows: [row]} =
             AdminOperations.conversation_explorer(scope, filters)

    assert row.session_public_id == matching.public_id
    assert row.session_status == "closed"
    assert row.input_tokens + row.output_tokens == 100
    assert row.estimated_cost_micros == 50
    refute row.session_public_id == excluded.public_id
    refute row.session_public_id == other.public_id
  end

  test "conversation explorer distinguishes empty and filtered-empty states" do
    scope = scope_fixture()

    assert %ConversationExplorer{rows: [], data_state: :empty} =
             AdminOperations.conversation_explorer(scope, Filters.parse!(%{}))

    assert %ConversationExplorer{rows: [], data_state: :filtered_empty} =
             AdminOperations.conversation_explorer(
               scope,
               Filters.parse!(%{"model" => "missing/model"})
             )

    assert %ConversationExplorer{rows: [], data_state: :page_empty} =
             AdminOperations.conversation_explorer(scope, Filters.parse!(%{"page" => "2"}))
  end

  defp set_last_seen(%Session{} = session, last_seen_at) do
    Session
    |> where([record], record.id == ^session.id)
    |> Repo.update_all(set: [last_seen_at: last_seen_at])
  end

  defp set_session_status(%Session{} = session, status) do
    session
    |> Session.update_changeset(%{status: status})
    |> Repo.update!()
  end

  defp turn_fixture(scope, session, suffix) do
    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "PRIVATE_#{suffix}",
               client_turn_id:
                 "conversation_explorer_#{suffix}_#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    turn
  end

  defp attempt_fixture(scope, session, turn, attrs) do
    attrs = Map.new(attrs)

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: turn.user_message_id,
        provider: "openrouter",
        model: Map.fetch!(attrs, :model),
        attempt_number: System.unique_integer([:positive]),
        input_hash: :crypto.hash(:sha256, "conversation-explorer-#{inspect(attrs)}"),
        input_message_count: 2,
        metadata: Map.get(attrs, :metadata, %{})
      })

    attempt
    |> Attempt.update_changeset(Map.drop(attrs, [:model]))
    |> Repo.update!()
  end
end
