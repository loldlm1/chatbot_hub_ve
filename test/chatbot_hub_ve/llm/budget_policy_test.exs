defmodule ChatbotHubVe.LLM.BudgetPolicyTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.LLM.BudgetPolicy
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Request

  test "allows requests inside configured cost limits" do
    scope = scope_fixture()
    request = request_fixture(scope, String.duplicate("a", 1_000))

    assert :ok = BudgetPolicy.check(scope, request, "openai/gpt-oss-20b")
  end

  test "blocks requests above the per-message cap" do
    scope = scope_fixture()
    request = request_fixture(scope, String.duplicate("a", 50_000))

    assert {:error, %Error{type: :budget_exceeded, metadata: metadata}} =
             BudgetPolicy.check(scope, request, "google/gemma-4-31b-it")

    assert metadata["estimated_cost_micros"] > metadata["max_cost_per_message_micros"]
  end

  defp request_fixture(scope, content) do
    Request.new!(scope, %{
      session_public_id: "chat_sess_123",
      messages: [Message.new!(:system, content)],
      max_output_tokens: 500
    })
  end
end
