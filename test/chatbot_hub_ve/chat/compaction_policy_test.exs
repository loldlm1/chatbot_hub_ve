defmodule ChatbotHubVe.Chat.CompactionPolicyTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.SessionSummary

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

  test "uses post-summary active context to reset future compaction decisions" do
    older_message = String.duplicate("contexto antiguo ", 320)
    recent_message = "necesito continuar con el tema actual"

    messages =
      Enum.map(1..8, fn sequence ->
        %Message{role: "user", sequence: sequence, content_redacted: older_message}
      end) ++
        [
          %Message{role: "user", sequence: 9, content_redacted: recent_message},
          %Message{role: "assistant", sequence: 10, content_redacted: "respuesta reciente"}
        ]

    policy = CompactionPolicy.new(trigger_tokens: 1_000, force_tokens: 1_400)

    summary = %SessionSummary{
      source_end_sequence: 8,
      summary_text_redacted: "Resumen compacto del contexto antiguo.",
      summary_token_estimate: 16
    }

    assert CompactionPolicy.decision(messages, policy: policy) == :required_before_provider_call
    assert CompactionPolicy.active_decision(messages, summary, policy: policy) == :not_needed

    assert Enum.map(
             CompactionPolicy.active_messages(messages, summary, policy: policy),
             & &1.sequence
           ) == [
             9,
             10
           ]
  end
end
