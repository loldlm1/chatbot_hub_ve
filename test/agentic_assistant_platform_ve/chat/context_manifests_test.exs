defmodule AgenticAssistantPlatformVe.Chat.ContextManifestsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.ContextManifests
  alias AgenticAssistantPlatformVe.LLM.Attempts

  test "refuses to persist a context manifest through another tenant scope" do
    owner_scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(owner_scope)
    user_message = chat_message_fixture(owner_scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(owner_scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 1,
        metadata: %{"workflow_phase" => "planner"}
      })

    assert {:error, :not_found} =
             ContextManifests.create_for_attempt(other_scope, attempt, %{
               "input_token_estimate" => 1
             })

    assert ContextManifests.list_for_attempts(owner_scope, [attempt.id]) == []
    assert ContextManifests.list_for_attempts(other_scope, [attempt.id]) == []
  end
end
