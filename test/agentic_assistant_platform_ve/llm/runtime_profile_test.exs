defmodule AgenticAssistantPlatformVe.LLM.RuntimeProfileTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.RuntimeProfile

  test "builds distinct runtime options for demo, production-like, and agentic profiles" do
    assert [model: "fake:test", workflow_contract: "planned_tool_answer", llm_opts: demo_opts] =
             RuntimeProfile.chat_response_attrs("demo", nil)

    assert demo_opts[:provider] == :fake
    assert demo_opts[:workflow_contract] == "planned_tool_answer"

    production_like =
      RuntimeProfile.chat_response_attrs(
        "live_production_like",
        "openai/gpt-oss-120b",
        daily_attempt_limit: 10
      )

    assert production_like[:llm_opts][:provider] == :openrouter
    assert production_like[:workflow_contract] == "planned_tool_answer"
    assert production_like[:llm_opts][:workflow_contract] == "planned_tool_answer"

    agentic =
      RuntimeProfile.chat_response_attrs("live_agentic", "openai/gpt-oss-120b")

    assert agentic[:workflow_contract] == "planned_tool_answer"
    assert agentic[:llm_opts][:workflow_contract] == "planned_tool_answer"

    paid =
      RuntimeProfile.chat_response_attrs("live_production_like", "openai/gpt-oss-120b")

    assert paid[:model] == "openai/gpt-oss-120b"
    assert paid[:llm_opts][:provider] == :openrouter
    assert paid[:llm_opts][:models] == ["openai/gpt-oss-120b"]
  end
end
