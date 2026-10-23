defmodule AgenticAssistantPlatformVe.AdminOperations.ReadModelsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{AdminOperations, Chat}
  alias AgenticAssistantPlatformVe.AdminOperations.{Filters, ConversationExplorer}

  test "conversation discovery is scoped, paginated and excludes all message content" do
    scope = scope_fixture()
    other = scope_fixture()

    for i <- 1..3 do
      session = chat_session_fixture(scope)
      chat_message_fixture(scope, session, "PRIVATE-DISCOVERY-#{i}")
    end

    foreign = chat_session_fixture(other)
    {:ok, filters} = Filters.parse(%{"page_size" => "2"})
    result = AdminOperations.conversation_explorer(scope, filters)
    assert length(result.rows) == 2
    assert result.page.has_more
    assert Enum.all?(result.rows, &(&1.dispatch_count == 0 and is_nil(&1.known_cost_micros)))
    refute inspect(result) =~ "PRIVATE-DISCOVERY"
    refute inspect(result) =~ foreign.public_id
    assert length(ConversationExplorer.list(scope, %{filters | page: 2}).rows) == 1
    {:ok, exact} = Filters.parse(%{"id" => foreign.public_id})
    assert ConversationExplorer.list(scope, exact).rows == []
    session = chat_session_fixture(scope)

    {:ok, _} =
      Chat.start_widget_turn(scope, session.public_id, "private",
        client_turn_id: "native-contract-regression",
        enqueue?: false
      )

    assert AdminOperations.tenant_workspace(scope).chat_activity.messages == 4
  end
end
