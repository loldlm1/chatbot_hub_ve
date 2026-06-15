defmodule AgenticAssistantPlatformVe.ChatFixtures do
  alias AgenticAssistantPlatformVe.Chat

  def unique_chat_origin do
    "https://chat-#{System.unique_integer([:positive])}.example.com"
  end

  def chat_session_fixture(scope, attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        origin: unique_chat_origin(),
        metadata: %{}
      })

    {:ok, session} = Chat.start_session(scope, attrs)
    session
  end

  def chat_message_fixture(scope, session, content \\ "Hello", attrs \\ []) do
    {:ok, %{message: message}} = Chat.append_user_message(scope, session, content, attrs)
    message
  end
end
