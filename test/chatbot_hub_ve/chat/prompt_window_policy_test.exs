defmodule ChatbotHubVe.Chat.PromptWindowPolicyTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.PromptWindowPolicy

  test "planner keeps latest user plus three prior transcript messages" do
    messages = messages(1..8)
    latest = List.last(messages)

    selected = PromptWindowPolicy.select(:planner, messages, latest)

    assert Enum.map(selected, & &1.sequence) == [5, 6, 7, 8]
  end

  test "tool orchestrator keeps only the latest user message" do
    messages = messages(1..8)
    latest = List.last(messages)

    selected = PromptWindowPolicy.select(:tool_orchestrator, messages, latest)

    assert Enum.map(selected, & &1.sequence) == [8]
  end

  test "final answer keeps latest user plus six prior transcript messages" do
    messages = messages(1..10)

    selected = PromptWindowPolicy.select(:final_answer, messages)

    assert Enum.map(selected, & &1.sequence) == [4, 5, 6, 7, 8, 9, 10]
  end

  test "manifest metadata exposes policy, limits, counts, and sequence range" do
    selected = messages(2..4)

    assert %{
             "transcript_window" => %{
               "policy" => "phase_43_fixed_count_v1",
               "phase" => "planner_after_tools",
               "prior_message_limit" => 3,
               "selected_message_count" => 3,
               "selected_sequence_range" => %{"start_sequence" => 2, "end_sequence" => 4}
             }
           } = PromptWindowPolicy.manifest_metadata(:planner_after_tools, selected)
  end

  defp messages(range) do
    Enum.map(range, fn sequence ->
      role = if rem(sequence, 2) == 0, do: "user", else: "assistant"
      %Message{id: sequence, sequence: sequence, role: role, content_redacted: "m#{sequence}"}
    end)
  end
end
