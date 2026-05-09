defmodule ChatbotHubVe.Chat.LocalCompactorTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.LocalCompactor

  test "creates deterministic bounded summaries from redacted messages" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, _result} =
             Chat.append_user_message(
               scope,
               session,
               "Busco zapatos rojos y mi correo es ana@example.com"
             )

    assert {:ok, _result} = Chat.append_user_message(scope, session, "Tambien talla 38")

    messages = Chat.list_recent_messages(scope, session)
    policy = CompactionPolicy.new(preserve_latest_messages: 0, summary_target_tokens: 40)

    assert {:ok, result} = LocalCompactor.compact(messages, policy: policy)

    assert result.provider == "local"
    assert result.model == "local:deterministic-compactor-v1"
    assert result.content =~ "Resumen local"
    assert result.content =~ "[EMAIL]"
    refute result.content =~ "ana@example.com"
    assert result.usage.input_tokens > 0
    assert result.usage.output_tokens > 0
  end
end
