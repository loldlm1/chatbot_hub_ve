defmodule ChatbotHubVe.Chat.PromptBuilderTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.PromptBuilder

  test "builds a Spanish Venezuela e-commerce prompt from redacted recent messages" do
    scope = scope_fixture()
    session = chat_session_fixture(scope, origin: "https://store.example.com")

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(
               scope,
               session,
               "Mi correo es ana@example.com y mi token chv_wgt_abc123XYZ"
             )

    assert {:ok, prompt} =
             PromptBuilder.build(scope, session, Chat.list_recent_messages(scope, session))

    [system_message, user_prompt_message] = prompt.messages
    assert system_message.role == "system"
    assert system_message.content =~ "Venezuela"
    assert system_message.content =~ "No inventes stock"
    assert system_message.content =~ "precios"
    assert user_prompt_message.role == "user"
    assert user_prompt_message.content == user_message.content_redacted
    assert user_prompt_message.content =~ "[EMAIL]"
    assert user_prompt_message.content =~ "[TOKEN]"
    refute inspect(prompt.messages) =~ "ana@example.com"
    refute inspect(prompt.messages) =~ "chv_wgt_abc123XYZ"
    assert byte_size(prompt.input_hash) == 32
    assert prompt.input_message_count == 2
  end

  test "bounds recent message context by configured character budget" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    long = String.duplicate("a", 900)

    assert {:ok, _result} = Chat.append_user_message(scope, session, long)

    assert {:ok, prompt} =
             PromptBuilder.build(scope, session, Chat.list_recent_messages(scope, session),
               max_input_characters: 80
             )

    assert Enum.map(prompt.messages, & &1.role) == ["system"]
  end
end
