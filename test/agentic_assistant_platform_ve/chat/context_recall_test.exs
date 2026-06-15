defmodule AgenticAssistantPlatformVe.Chat.ContextRecallTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.ContextRecall

  test "selects only older relevant sanitized fragments when explicitly enabled" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{message: old_user}} =
             Chat.append_user_message(scope, session, "Estoy reparando el techo de tejas")

    assert {:ok, _message} =
             Chat.append_assistant_message(scope, session, "Puede usar sellador para techo")

    assert {:ok, %{message: latest_user}} =
             Chat.append_user_message(scope, session, "Que me dijiste del techo de tejas?")

    recall =
      ContextRecall.select(Chat.list_recent_messages(scope, session), latest_user,
        enabled: true,
        recent_messages: [latest_user],
        top_k: 1,
        token_cap: 120,
        threshold: 0.2
      )

    assert recall.status == "used"
    assert [%{"sequence" => sequence, "content_redacted" => content}] = recall.fragments
    assert sequence == old_user.sequence
    assert content =~ "techo de tejas"

    assert ContextRecall.prompt_text(recall) =~ "<recuerdo_de_contexto_anterior>"
    assert ContextRecall.prompt_text(recall) =~ "<sequence>#{old_user.sequence}</sequence>"
    assert ContextRecall.prompt_text(recall) =~ "<role>user</role>"
    assert ContextRecall.prompt_text(recall) =~ "<politica_de_uso_del_recuerdo>"
  end
end
