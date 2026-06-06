defmodule ChatbotHubVe.LLM.ContractFailureTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.ContractFailure
  alias ChatbotHubVe.LLM.Error

  test "classifies retryable strict structured-output failures" do
    invalid_json =
      Error.invalid_response("invalid", %{
        "contract_failure" => "invalid_json"
      })

    classification = ContractFailure.classify(invalid_json)

    assert classification.failure == "invalid_json"
    assert classification.category == "invalid_structured_output"
    assert classification.retryable == true
    assert classification.route_fallback == true
    assert classification.terminal == false

    blank = ContractFailure.classify("blank_answer_text")
    assert blank.category == "blank_structured_answer"
    assert blank.retryable == true

    missing = ContractFailure.classify("missing_required_fields")
    assert missing.category == "invalid_structured_shape"
    assert missing.route_fallback == true
  end

  test "keeps message refusals terminal even with a retryable contract failure" do
    error =
      Error.invalid_response("missing content", %{
        "contract_failure" => "missing_message_content",
        "message_refusal_present" => true
      })

    classification = ContractFailure.classify(error)

    assert classification.failure == "message_refusal"
    assert classification.category == "message_refusal"
    assert classification.message_refusal == true
    assert classification.retryable == false
    assert classification.route_fallback == false
    assert classification.terminal == true
  end

  test "keeps policy, payment, and size failures terminal" do
    for error <- [
          Error.safety_blocked(),
          Error.payment_required(),
          Error.unauthorized(),
          Error.budget_exceeded(),
          Error.content_too_large(),
          Error.invalid_request()
        ] do
      classification = ContractFailure.classify(error)

      assert classification.retryable == false
      assert classification.route_fallback == false
      assert classification.terminal == true
    end
  end

  test "allows retry and fallback for provider transport failures" do
    classification = ContractFailure.classify(Error.timeout("Provider timed out"))

    assert classification.failure == "timeout"
    assert classification.retryable == true
    assert classification.route_fallback == true
    assert classification.terminal == false
  end

  test "normalizes AgentMemory semantic validation failures without candidate content" do
    classification =
      ContractFailure.classify(
        "{:memory_content_forbidden, [\"new_memory\", \"Ana wants unsupported private data\"]}"
      )

    assert classification.failure == "unsafe_semantic_validation_output"
    assert classification.category == "unsafe_semantic_validation_output"
    assert classification.retryable == true
    assert classification.route_fallback == true
    refute inspect(classification) =~ "Ana wants"
    refute inspect(classification) =~ "new_memory"
  end

  test "classifies unsupported grounding claims as same-route repairable only" do
    error =
      Error.invalid_response("Assistant answer includes unsupported grounded claims", %{
        "contract_failure" => "unsupported_grounding_claims",
        "unsupported_claim_categories" => ["price", "delivery"],
        "unsupported_claim_count" => 2
      })

    classification = ContractFailure.classify(error)

    assert classification.failure == "unsupported_grounding_claims"
    assert classification.category == "claim_grounding_failure"
    assert classification.retryable == true
    assert classification.route_fallback == false
    assert classification.terminal == false
    refute inspect(classification) =~ "Assistant answer"
  end
end
