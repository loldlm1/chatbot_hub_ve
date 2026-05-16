defmodule ChatbotHubVe.LLM.RuntimeProfileTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.RuntimeProfile

  test "builds distinct runtime options for demo, production-like, and agentic profiles" do
    assert [model: "fake:test", llm_opts: demo_opts] =
             RuntimeProfile.chat_response_attrs("demo", nil)

    assert demo_opts[:provider] == :fake

    production_like =
      RuntimeProfile.chat_response_attrs(
        "live_production_like",
        "openai/gpt-oss-120b:free",
        daily_attempt_limit: 10
      )

    assert production_like[:llm_opts][:provider] == :openrouter
    assert production_like[:llm_opts][:tools_enabled] == false
    refute Keyword.has_key?(production_like[:llm_opts], :reasoning)

    agentic =
      RuntimeProfile.chat_response_attrs("live_agentic", "openai/gpt-oss-120b:free")

    assert agentic[:llm_opts][:tools_enabled]
    refute Keyword.has_key?(agentic[:llm_opts], :reasoning)

    cerebras =
      RuntimeProfile.chat_response_attrs("live_production_like", "cerebras/gpt-oss-120b")

    assert cerebras[:model] == "gpt-oss-120b"
    assert cerebras[:llm_opts][:provider] == :cerebras
    assert cerebras[:llm_opts][:model] == "gpt-oss-120b"
    assert cerebras[:llm_opts][:cerebras_route_id] == "cerebras/gpt-oss-120b"

    cerebras_agentic =
      RuntimeProfile.chat_response_attrs("live_agentic", "cerebras/gpt-oss-120b")

    assert cerebras_agentic[:llm_opts][:tools_enabled] == false
    assert cerebras_agentic[:llm_opts][:tool_contract_mode] == :structured_output_without_tools
  end
end
