defmodule ChatbotHubVe.AdminOperations.ReadModelsTest do
  use ChatbotHubVe.DataCase, async: false

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.AdminOperations.ConversationExplorer
  alias ChatbotHubVe.AdminOperations.Filters
  alias ChatbotHubVe.AdminOperations.OperationsOverview
  alias ChatbotHubVe.AdminOperations.TenantWorkspace
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.Attempts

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
    refute inspect(workspace) =~ "WORKSPACE_PRIVATE_MESSAGE"
    refute inspect(workspace) =~ "OTHER_PRIVATE_MESSAGE"

    assert_raise FunctionClauseError, fn ->
      AdminOperations.tenant_workspace(scope.tenant_id)
    end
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
        [:chatbot_hub_ve, :repo, :query],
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
