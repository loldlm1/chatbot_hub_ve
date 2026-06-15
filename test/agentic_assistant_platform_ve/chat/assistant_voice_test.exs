defmodule AgenticAssistantPlatformVe.Chat.AssistantVoiceTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.AssistantVoice

  test "planner voice is compact and visible-output focused" do
    voice = AssistantVoice.planner()

    assert voice =~ "<voz_del_asistente>"
    assert voice =~ "persona practica de tienda"
    assert voice =~ "una sola aclaracion util"
    assert String.length(voice) < 320
    refute voice =~ "answer_now"
    refute voice =~ "needs_clarification"
    refute voice =~ "tool_calls"
  end

  test "final answer voice is human-like without internal tool instructions" do
    voice = AssistantVoice.final_answer()

    assert voice =~ "persona practica de tienda"
    assert voice =~ "amable"
    assert voice =~ "espanol venezolano neutro"
    assert String.length(voice) < 360
    refute voice =~ "planner_state"
    refute voice =~ "tool_orchestrator"
  end
end
