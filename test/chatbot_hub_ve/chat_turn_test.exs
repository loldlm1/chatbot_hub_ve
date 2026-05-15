defmodule ChatbotHubVe.ChatTurnTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Chat.Workers.TurnWorker

  test "widget turns dedupe repeated client ids and complete through one durable job" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: first_turn, created?: true}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_same_123"
             )

    assert {:ok, %{turn: second_turn, created?: false}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola otra vez",
               client_turn_id: "widget_turn_same_123"
             )

    assert first_turn.id == second_turn.id
    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]

    assert :ok =
             perform_job(TurnWorker, %{
               "tenant_id" => scope.tenant_id,
               "chat_turn_id" => first_turn.id
             })

    assert %Turn{status: "completed", public_status: "completed"} =
             Chat.get_turn(scope, first_turn.id)

    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == [
             "user",
             "assistant"
           ]
  end

  test "explicit retry requeues a failed turn without duplicating the user message" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "widget_turn_retry_123"
             )

    assert {:ok, _turn} =
             turn
             |> Turn.update_changeset(%{
               status: "failed",
               public_status: "failed",
               error_type: "timeout",
               error_message: "Provider timed out"
             })
             |> Repo.update()

    assert {:ok, retried_turn} =
             Chat.retry_widget_turn(scope, session.public_id, turn.public_id)

    assert retried_turn.status == "queued"
    assert retried_turn.public_status == "searching"
    assert retried_turn.retry_count == 1
    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]
  end
end
