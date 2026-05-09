defmodule ChatbotHubVe.Chat.CompactionPolicyTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.Message

  test "uses the planned token thresholds and summary limits" do
    policy = CompactionPolicy.new()

    assert policy.trigger_tokens == 12_000
    assert policy.force_tokens == 16_000
    assert policy.summary_target_tokens == 2_000
    assert policy.summary_max_tokens == 5_000
    assert policy.preserve_latest_messages == 6
  end

  test "classifies compaction boundaries" do
    assert CompactionPolicy.decision(11_999) == :not_needed
    assert CompactionPolicy.decision(12_000) == :schedule
    assert CompactionPolicy.decision(15_999) == :schedule
    assert CompactionPolicy.decision(16_000) == :required_before_provider_call
  end

  test "splits compactable older turns from latest turns" do
    messages =
      for sequence <- 1..5 do
        %Message{role: "user", sequence: sequence, content_redacted: "mensaje #{sequence}"}
      end

    policy = CompactionPolicy.new(preserve_latest_messages: 2)

    assert Enum.map(
             CompactionPolicy.compactable_messages(messages, policy: policy),
             & &1.sequence
           ) ==
             [1, 2, 3]

    assert Enum.map(CompactionPolicy.latest_messages(messages, policy: policy), & &1.sequence) ==
             [4, 5]
  end
end
