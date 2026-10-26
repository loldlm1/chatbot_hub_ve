defmodule AgenticAssistantPlatformVe.Chat.RedactorTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.Chat.Redactor

  test "whole capabilities take precedence over overlapping phone-like digits" do
    capability = "cvc_" <> String.duplicate("1", 10) <> String.duplicate("A", 33)
    assert {"[TOKEN]", _} = Redactor.redact(capability)

    for split <- 0..byte_size(capability) do
      {left, right} = String.split_at(capability, split)
      {first, pending} = Redactor.stream_push("", left)
      {second, pending} = Redactor.stream_push(pending, right <> " ")
      {last, _} = Redactor.redact(pending)
      assert first <> second <> last == "[TOKEN] "
    end
  end
end
