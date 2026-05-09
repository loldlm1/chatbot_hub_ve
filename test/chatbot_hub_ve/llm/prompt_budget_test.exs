defmodule ChatbotHubVe.LLM.PromptBudgetTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.PromptBudget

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
end
