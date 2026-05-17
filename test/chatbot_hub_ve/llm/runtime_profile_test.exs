defmodule ChatbotHubVe.LLM.RuntimeProfileTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.RuntimeProfile

  test "builds distinct runtime options for demo, production-like, and agentic profiles" do
    assert [model: "fake:test", workflow_contract: "direct_answer", llm_opts: demo_opts] =
             RuntimeProfile.chat_response_attrs("demo", nil)

    assert demo_opts[:provider] == :fake
    assert demo_opts[:workflow_contract] == "direct_answer"

    production_like =
      RuntimeProfile.chat_response_attrs(
        "live_production_like",
        "openai/gpt-oss-120b:free",
        daily_attempt_limit: 10
      )

    assert production_like[:llm_opts][:provider] == :openrouter
    assert production_like[:workflow_contract] == "planned_answer"
    assert production_like[:llm_opts][:workflow_contract] == "planned_answer"

    agentic =
      RuntimeProfile.chat_response_attrs("live_agentic", "openai/gpt-oss-120b:free")

    assert agentic[:workflow_contract] == "planned_tool_answer"
    assert agentic[:llm_opts][:workflow_contract] == "planned_tool_answer"

    cerebras =
      RuntimeProfile.chat_response_attrs("live_production_like", "cerebras/gpt-oss-120b")

    assert cerebras[:model] == "gpt-oss-120b"
    assert cerebras[:llm_opts][:provider] == :cerebras
    assert cerebras[:llm_opts][:model] == "gpt-oss-120b"
    assert cerebras[:llm_opts][:cerebras_route_id] == "cerebras/gpt-oss-120b"

    cerebras_agentic =
      RuntimeProfile.chat_response_attrs("live_agentic", "cerebras/gpt-oss-120b")

    assert cerebras_agentic[:workflow_contract] == "planned_tool_answer"
    assert cerebras_agentic[:llm_opts][:workflow_contract] == "planned_tool_answer"
  end
end
