defmodule AgenticAssistantPlatformVe.LLM.BudgetPolicyTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.BudgetPolicy
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request

  test "allows requests inside configured cost limits" do
    scope = scope_fixture()
    request = request_fixture(scope, String.duplicate("a", 1_000))

    assert :ok = BudgetPolicy.check(scope, request, "openai/gpt-oss-20b")
  end

  test "blocks requests above the per-message cap" do
    scope = scope_fixture()
    request = request_fixture(scope, String.duplicate("a", 500_000))

    assert {:error, %Error{type: :budget_exceeded, metadata: metadata}} =
             BudgetPolicy.check(scope, request, "google/gemma-4-31b-it")

    assert metadata["estimated_cost_micros"] > metadata["max_cost_per_message_micros"]
  end

  test "blocks live QA after the configured daily OpenRouter attempt cap" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session)

    assert {:ok, _attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "openrouter",
               model: "openai/gpt-oss-20b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "test"),
               input_message_count: 1
             })

    request = request_fixture(scope, "hello")

    assert {:error, %Error{type: :budget_exceeded, metadata: metadata}} =
             BudgetPolicy.check(scope, request, "openai/gpt-oss-20b",
               live_qa: true,
               live_qa_daily_attempt_limit: 1
             )

    assert metadata["current_daily_openrouter_attempts"] == 1
    assert metadata["max_daily_openrouter_attempts"] == 1
  end

  defp request_fixture(scope, content) do
    Request.new!(scope, %{
      session_public_id: "chat_sess_123",
      messages: [Message.new!(:system, content)],
      max_output_tokens: 500
    })
  end
end
