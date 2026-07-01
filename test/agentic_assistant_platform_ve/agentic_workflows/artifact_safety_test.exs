defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafetyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  test "allows safe workflow metadata" do
    assert ArtifactSafety.safe?(%{
             "prompt_refs" => [
               %{
                 "name" => "planner_contract",
                 "version" => "current",
                 "hash" => "placeholder"
               }
             ],
             "token_budget" => %{"max_llm_attempts" => 7},
             "tool_grants" => [%{"side_effect_class" => "read_only"}]
           })
  end

  test "rejects unsafe keys recursively in maps and lists" do
    payload = %{
      "agents" => [
        %{
          "id" => "agent.planner",
          "metadata" => %{"raw_prompt" => "private prompt body"}
        }
      ]
    }

    assert ArtifactSafety.unsafe_path(payload) == [
             "agents",
             "0",
             "metadata",
             "raw_prompt"
           ]
  end

  test "rejects token-shaped strings without echoing the token" do
    payload = %{"metadata" => %{"note" => "Authorization: Bearer abcdefghijklmnop"}}

    assert ArtifactSafety.unsafe_path(payload) == ["metadata", "note", "value"]
  end
end
