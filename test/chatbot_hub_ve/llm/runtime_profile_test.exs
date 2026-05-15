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
  end
end
