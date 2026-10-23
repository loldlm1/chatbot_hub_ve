defmodule AgenticAssistantPlatformVe.AdminOperations.NativeDiagnosticsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{AdminOperations, Chat, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{TurnExecution, MemoryFixtures}
  alias AgenticAssistantPlatformVe.Usage.Analytics
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  test "native session and turn diagnostics enforce ownership and exclude private state" do
    MemoryFixtures.enable()
    scope = scope_fixture()
    session = chat_session_fixture(scope, %{metadata: %{secret: "PRIVATE-SESSION-KEY"}})

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "Hola",
        client_turn_id: "native-audit",
        enqueue?: false
      )

    {:ok, run} = TurnExecution.enqueue(scope, turn)
    {:ok, memory} = AgenticAssistantPlatformVe.AgentMemory.upsert_session(scope, session)

    {:ok, summary} =
      AgenticAssistantPlatformVe.AgentMemory.create_session_summary(scope, memory, %{
        summary_type: "current_state",
        content_redacted: "Finite source-bound summary",
        source_start_sequence: 1,
        source_end_sequence: 1,
        source_message_ids: [turn.user_message_id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    assert DateTime.compare(summary.expires_at, turn.user_message.retention_until) != :gt

    Repo.update_all(
      from(r in AgenticAssistantPlatformVe.AgentRuntime.Run, where: r.id == ^run.id),
      set: [lease_token: Ecto.UUID.generate()]
    )

    child_id = Ecto.UUID.generate()

    child = %{
      run
      | id: child_id,
        parent_id: run.id,
        chat_turn_id: nil,
        turn_generation: nil,
        conversation_key: "child:" <> child_id
    }

    Repo.insert!(child)
    assert {:ok, audit} = AdminOperations.turn_audit(scope, turn.public_id)
    assert is_nil(audit.current_summary)
    assert Enum.any?(audit.runs, &(&1.id == child_id))
    row = Enum.find(audit.runs, &(&1.id == run.id))
    assert row.id == run.id
    refute Map.has_key?(row, :lease_token)
    refute Map.has_key?(row, :conversation_key)
    refute inspect(audit) =~ "PRIVATE-SESSION-KEY"
    assert {:ok, session_audit} = AdminOperations.chat_session_audit(scope, session.public_id)
    assert is_nil(session_audit.current_summary)
    assert session_audit.analytics.provider_request_count == 0
    assert is_nil(session_audit.analytics.provider_actual_cost_micros)
    assert {:error, :not_found} = AdminOperations.turn_audit(scope_fixture(), turn.public_id)

    assert {:error, :not_found} =
             AdminOperations.chat_session_audit(scope_fixture(), session.public_id)

    old = DateTime.add(DateTime.utc_now(:second), -1)

    Repo.update_all(from(m in Chat.Message, where: m.chat_session_id == ^session.id),
      set: [retention_until: old]
    )

    assert {:ok, %{transcript: []}} = AdminOperations.chat_session_audit(scope, session.public_id)
  end

  test "native analytics has bounded windows, nullable observations and fixed tenant ownership" do
    scope = scope_fixture()
    filters = Filters.default()
    result = Analytics.tenant(scope, %{filters | tenant_id: scope_fixture().tenant_id})
    assert result.contract == "native_agent_analytics_v1"
    assert result.tenant_id == scope.tenant_id
    assert result.summary.dispatch_count == 0
    assert is_nil(result.summary.provider_actual_cost_micros)
    assert result.coverage.cost_dispatches == 0
    refute result.raw_content_available?

    assert_raise ArgumentError, fn ->
      Analytics.global(%{filters | date_from: Date.add(filters.date_to, -31)})
    end
  end
end
