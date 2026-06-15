defmodule AgenticAssistantPlatformVe.Chat.PromptWindowPolicyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
  alias AgenticAssistantPlatformVe.Chat.PromptPack
  alias AgenticAssistantPlatformVe.Chat.PromptWindowPolicy
  alias AgenticAssistantPlatformVe.LLM.PromptBudget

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
               "phase" => "planner",
               "prior_message_limit" => 3,
               "selected_message_count" => 3,
               "selected_sequence_range" => %{"start_sequence" => 2, "end_sequence" => 4}
             }
           } = PromptWindowPolicy.manifest_metadata(:planner, selected)
  end

  test "layer window omits optional volatile layers before truncating required stable layers" do
    {:ok, pack} =
      PromptPack.build([
        PromptPack.layer(
          PromptLayerRegistry.get!("final_answer_contract"),
          String.duplicate("s", 80)
        ),
        PromptPack.layer(
          PromptLayerRegistry.get!("workflow_state"),
          String.duplicate("v", 400)
        ),
        PromptPack.layer(
          PromptLayerRegistry.get!("latest_user_message"),
          "Busco un taladro compacto"
        )
      ])

    assert {:ok, window} = PromptPack.enforce_window(pack.messages, tiny_budget(40))

    assert Enum.map(window.messages, & &1.metadata["context_layer"]) == [
             "final_answer_contract",
             "latest_user_message"
           ]

    assert window.metadata["omitted_count"] == 1

    assert [%{"layer" => "workflow_state", "tier" => "volatile"}] =
             window.metadata["omitted_layers"]

    assert hd(window.messages).content == String.duplicate("s", 80)
  end

  test "layer window fails clearly when required layers exceed the hard cap" do
    {:ok, pack} =
      PromptPack.build([
        PromptPack.layer(
          PromptLayerRegistry.get!("final_answer_contract"),
          String.duplicate("s", 200)
        )
      ])

    assert {:error, {:required_prompt_layers_exceed_hard_cap, metadata}} =
             PromptPack.enforce_window(pack.messages, tiny_budget(40))

    assert metadata["policy"] == "phase_50_layer_window_v1"
    assert metadata["required_token_estimate"] > metadata["hard_input_cap_tokens"]

    assert [%{"layer" => "final_answer_contract", "required" => true}] =
             metadata["omitted_layers"]
  end

  defp messages(range) do
    Enum.map(range, fn sequence ->
      role = if rem(sequence, 2) == 0, do: "user", else: "assistant"
      %Message{id: sequence, sequence: sequence, role: role, content_redacted: "m#{sequence}"}
    end)
  end

  defp tiny_budget(token_cap) do
    PromptBudget.new(
      target_input_tokens: token_cap,
      normal_input_cap_tokens: token_cap,
      soft_overflow_tokens: token_cap,
      hard_input_cap_tokens: token_cap,
      session_compaction_min_tokens: token_cap,
      session_compaction_max_tokens: token_cap
    )
  end
end
