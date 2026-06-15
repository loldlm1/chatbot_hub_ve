defmodule AgenticAssistantPlatformVe.LLM.CostEstimatorTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.CostEstimator
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request

  test "estimates costs in micros for exact model prices" do
    assert {:ok, estimate} = CostEstimator.estimate("openai/gpt-oss-120b", 1_500, 500)

    assert estimate.input_tokens == 1_500
    assert estimate.output_tokens == 500
    assert estimate.estimated_cost_micros == 149
  end

  test "uses the worst case across a fallback list" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_123",
        messages: [Message.new!(:system, String.duplicate("a", 20_480))],
        max_output_tokens: 500
      })

    assert {:ok, estimate} =
             CostEstimator.estimate_request(request, [
               "openai/gpt-oss-120b",
               "google/gemma-4-26b-a4b-it"
             ])

    assert estimate.input_tokens >= 5_120
    assert estimate.max_completion_tokens == 500
    assert estimate.worst_model == "google/gemma-4-26b-a4b-it"
  end

  test "estimates staging free models at zero cost" do
    assert {:ok, estimate} = CostEstimator.estimate("openai/gpt-oss-120b:free", 1_500, 500)

    assert estimate.input_tokens == 1_500
    assert estimate.output_tokens == 500
    assert estimate.estimated_cost_micros == 0
  end

  test "rejects unknown model ids" do
    assert {:error, %Error{type: :configuration_error}} =
             CostEstimator.estimate("unknown/model", 1_500, 500)
  end
end
