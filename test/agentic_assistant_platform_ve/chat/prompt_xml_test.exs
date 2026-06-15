defmodule AgenticAssistantPlatformVe.Chat.PromptXmlTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.PromptXml

  test "renders escaped deterministic XML for nested maps and lists" do
    xml =
      PromptXml.render(
        "workflow_state",
        %{
          "phase" => "planner_after_tools",
          "allowed_next_actions" => ["final_answer", "needs_clarification"],
          "query_history" => [
            %{"query" => "limpiador <poceta>", "round" => 1}
          ],
          "empty" => "",
          "safe" => true
        },
        item_tags: %{
          "allowed_next_actions" => "action",
          "query_history" => "query"
        }
      )

    assert xml =~ "<workflow_state>"
    assert xml =~ "<allowed_next_actions>"
    assert xml =~ "<action>final_answer</action>"
    assert xml =~ "<query_history>"
    assert xml =~ "<query>"
    assert xml =~ "<query>limpiador &lt;poceta&gt;</query>"
    assert xml =~ "<round>1</round>"
    assert xml =~ "<safe>true</safe>"
    refute xml =~ "<empty>"
    refute xml =~ "{"
    refute xml =~ "\"phase\""
  end

  test "renders policy rules without markdown bullets" do
    xml = PromptXml.rules("policy", ["Primera regla.", "Segunda regla."])

    assert xml == "<policy>\n<rule>Primera regla.</rule>\n<rule>Segunda regla.</rule>\n</policy>"
    refute xml =~ ~r/^\s*-\s/m
  end
end
