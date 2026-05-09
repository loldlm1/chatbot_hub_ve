defmodule ChatbotHubVe.Chat.SummaryPromptBuilderTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.SummaryPromptBuilder

  test "builds a bounded summary prompt from older redacted messages only" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    for index <- 1..4 do
      assert {:ok, _result} =
               Chat.append_user_message(
                 scope,
                 session,
                 "Mensaje #{index} email ana#{index}@example.com token chv_wgt_abc123XYZ"
               )
    end

    messages = Chat.list_recent_messages(scope, session)
    policy = CompactionPolicy.new(preserve_latest_messages: 1, summary_max_tokens: 200)

    assert {:ok, prompt} = SummaryPromptBuilder.build(scope, session, messages, policy: policy)

    assert Enum.map(prompt.messages, & &1.role) == ["system", "user"]
    assert prompt.source_message_count == 3
    assert prompt.source_start_sequence == 1
    assert prompt.source_end_sequence == 3

    prompt_text = List.last(prompt.messages).content
    assert prompt_text =~ "[1] user:"
    assert prompt_text =~ "[EMAIL]"
    assert prompt_text =~ "[TOKEN]"
    refute prompt_text =~ "ana1@example.com"
    refute prompt_text =~ "chv_wgt_abc123XYZ"
  end

  test "validates and bounds summaries" do
    policy = CompactionPolicy.new(summary_target_tokens: 2, summary_max_tokens: 2)

    assert {:ok, "12345678"} = SummaryPromptBuilder.validate_summary("123456789", policy: policy)
    assert {:error, :empty_summary} = SummaryPromptBuilder.validate_summary("   ")
  end
end
