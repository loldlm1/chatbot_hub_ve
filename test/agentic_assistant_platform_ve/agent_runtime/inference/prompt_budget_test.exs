defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudgetTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Message
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget

  test "loads the planned target, cap, overflow, and compaction defaults" do
    budget = PromptBudget.new()

    assert budget.target_input_tokens == 5_120
    assert budget.normal_input_cap_tokens == 8_192
    assert budget.soft_overflow_tokens == 10_240
    assert budget.hard_input_cap_tokens == 12_288
    assert budget.session_compaction_min_tokens == 12_000
    assert budget.session_compaction_max_tokens == 16_000
    assert budget.summary_target_tokens == 2_000
    assert budget.summary_max_tokens == 5_000
    assert budget.summary_preserve_latest_messages == 6
  end

  test "estimates message tokens deterministically" do
    messages = [
      Message.new!(:system, String.duplicate("a", 20)),
      Message.new!(:user, String.duplicate("b", 20))
    ]

    assert PromptBudget.messages_tokens(messages) == 18
  end

  test "detects compaction and hard cap boundaries" do
    refute PromptBudget.compact_session?(11_999)
    assert PromptBudget.compact_session?(12_000)

    assert PromptBudget.within_hard_cap?(12_288)
    refute PromptBudget.within_hard_cap?(12_289)
  end

  test "supports deterministic 8k, 16k, and 32k budget profiles" do
    eight = PromptBudget.new(mode: "8k")
    sixteen = PromptBudget.new(mode: "16k")
    thirty_two = PromptBudget.new(mode: "32k")

    assert eight.metadata.budget_mode == "8k"
    assert eight.normal_input_cap_tokens == 8_192
    assert eight.session_compaction_min_tokens == 8_192

    assert sixteen.metadata.budget_mode == "16k"
    assert sixteen.normal_input_cap_tokens == 16_384
    assert sixteen.session_compaction_min_tokens == 16_000
    assert sixteen.hard_input_cap_tokens > eight.hard_input_cap_tokens

    assert thirty_two.metadata.budget_mode == "32k"
    assert thirty_two.normal_input_cap_tokens == 32_768
    assert thirty_two.session_compaction_min_tokens == 32_000
    assert thirty_two.hard_input_cap_tokens > sixteen.hard_input_cap_tokens
  end
end
