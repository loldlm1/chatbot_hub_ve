defmodule AgenticAssistantPlatformVe.Chat.AssistantVoiceTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.AssistantVoice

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
