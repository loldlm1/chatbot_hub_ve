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

  test "rejects unsafe Phase 63 context artifact keys" do
    unsafe_keys = ~w(
      authorization
      credential
      hidden_reasoning
      provider_request
      provider_response
      raw_message
      raw_prompt
      reasoning_content
      reasoning_trace
      secret
      token
      token_digest
      tool_args
      tool_result
      transcript
    )

    for key <- unsafe_keys do
      payload = %{"context_policy" => %{key => "private"}}
      assert ["context_policy", ^key] = ArtifactSafety.unsafe_path(payload)
    end
  end
end
