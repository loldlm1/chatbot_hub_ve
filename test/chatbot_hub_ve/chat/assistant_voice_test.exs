defmodule ChatbotHubVe.Chat.AssistantVoiceTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.AssistantVoice

  test "planner voice is compact and visible-output focused" do
    voice = AssistantVoice.planner()

    assert voice =~ "<voz_del_asistente>"
    assert voice =~ "answer_now"
    assert voice =~ "needs_clarification"
    refute voice =~ "tool_calls"
  end

  test "final answer voice is human-like without internal tool instructions" do
    voice = AssistantVoice.final_answer()

    assert voice =~ "persona practica de tienda"
    assert voice =~ "amable"
    refute voice =~ "planner_state"
    refute voice =~ "tool_orchestrator"
  end
end
